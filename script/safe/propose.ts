// Safe proposer. Runs the Solidity script behind an action, which returns the call `(to, data)` the Safe
// must execute (deploying a new implementation first for upgrades), then simulates that call from the
// Safe, signs it on a Ledger owned by one of the Safe owners and proposes it to the Safe Transaction Service.
//
//   bun run safe:propose -- payment-module/upgrade <proxy> --ledger
//   bun run safe:propose -- module-keeper/add-to-allowlist <moduleKeeper> "[<module>,...]" --ledger
//
// Actions are the scripts in script/safe/actions/<contract>/<action>.s.sol (see SafeScript.s.sol); adding a
// script there adds an action.

import { parseArgs } from "node:util";
import { decodeFunctionData, getAddress, isAddress, parseAbi } from "viem";
import {
  fullBuildForUpgrade,
  listProposalScripts,
  readReturnedCallFromBroadcast,
  runForgeScript,
} from "./lib/forge.ts";
import { assertSafeOwner, createSafeContext, proposeSafeCall, Sender } from "./lib/propose.ts";
import { describeSigner, forgeWalletFlags, getSignerAddress, Signer } from "./lib/signer.ts";

function usage(error: string): never {
  const scripts = listProposalScripts();
  const width = Math.max(...scripts.map((s) => s.name.length)) + 2;
  const actions = scripts
    .map((s) => `  ${s.name.padEnd(width)}${s.kind === "upgrade" ? "deploys an implementation" : ""}`.trimEnd())
    .join("\n");
  console.error(`${error}

Usage:
  bun run safe:propose -- <action> [<run arg>...] (--ledger [--hd-path <path>] | --account <name>) [options] [-- <forge script args>]

Actions (arguments: the run() parameters of script/safe/actions/<action>.s.sol):
${actions}

Signer (a Safe owner; also pays for implementation deployments):
  --ledger               Sign with a connected Ledger
  --hd-path <path>       Ledger derivation path (default: Foundry's, m/44'/60'/0'/0/0)
  --account <name>       Sign with a \`cast wallet\` keystore instead

Options:
  --safe <address>       Safe owning the target (default: SAFE_ADDRESS env)
  --rpc-url <url>        RPC of the target chain (default: RPC_URL env); the chain id is read from it
  --skip-forge           Upgrades: don't deploy; use the call from the latest broadcast
  --no-verify            Upgrades: don't verify the implementation on the block explorer
  --dry-run              Simulate only: no broadcast, no signing, no proposal
  -- <args>              Everything after a second \`--\` is passed to \`forge script\`

Env:
  RPC_URL, SAFE_ADDRESS, SAFE_API_KEY, ETHERSCAN_API_KEY (for --verify)
`);
  process.exit(1);
}

function parseCommandLine() {
  let parsed;
  try {
    // Strict: a mistyped option (e.g. `--dryrun`) is an error instead of being silently ignored.
    parsed = parseArgs({
      args: process.argv.slice(2),
      allowPositionals: true,
      strict: true,
      tokens: true,
      options: {
        ledger: { type: "boolean" },
        "hd-path": { type: "string" },
        account: { type: "string" },
        safe: { type: "string" },
        "rpc-url": { type: "string" },
        "skip-forge": { type: "boolean" },
        "no-verify": { type: "boolean" },
        "dry-run": { type: "boolean" },
      },
    });
  } catch (err) {
    usage(err instanceof Error ? err.message : String(err));
  }
  const { values, tokens } = parsed;

  // Positionals before `--` are the action and its run() arguments; the ones after go to forge.
  const terminator = tokens.find((t) => t.kind === "option-terminator")?.index ?? Infinity;
  const positionals = (before: boolean) =>
    tokens.flatMap((t) => (t.kind === "positional" && t.index < terminator === before ? [t.value] : []));
  const [actionName, ...scriptArgs] = positionals(true);

  const script = listProposalScripts().find((s) => s.name === actionName);
  if (!script) usage(actionName ? `Unknown action: ${actionName}` : "Missing action");

  const safe = values.safe ?? process.env.SAFE_ADDRESS;
  if (!safe || !isAddress(safe, { strict: false })) usage("Missing or invalid SAFE_ADDRESS env or --safe");

  const rpcUrl = values["rpc-url"] ?? process.env.RPC_URL;
  if (!rpcUrl) usage("Missing RPC_URL env or --rpc-url");

  if (values.ledger && values.account) usage("Use either --ledger or --account, not both");
  if (values["hd-path"] && !values.ledger) usage("--hd-path is only valid with --ledger");
  const signer: Signer | undefined = values.ledger
    ? { kind: "ledger", hdPath: values["hd-path"] }
    : values.account
      ? { kind: "account", name: values.account }
      : undefined;
  const dryRun = values["dry-run"] ?? false;
  if (!signer && !dryRun) usage("Missing signer: pass --ledger or --account <name>");

  const skipForge = values["skip-forge"] ?? false;
  if (skipForge && script.kind !== "upgrade") usage("--skip-forge only applies to upgrades");

  return {
    script,
    scriptArgs,
    safe: getAddress(safe),
    rpcUrl,
    signer,
    skipForge,
    verify: !values["no-verify"],
    dryRun,
    forgeExtra: positionals(false),
  };
}

async function main() {
  const args = parseCommandLine();
  const { script } = args;
  const ctx = await createSafeContext(args.rpcUrl, args.safe);

  // Resolve and check the signer before running anything, so a wrong device / account fails fast.
  let sender: Sender | undefined;
  if (args.signer && !args.dryRun) {
    const address = getSignerAddress(args.signer);
    await assertSafeOwner(ctx, address);
    console.log(`Signer:          ${address} (${describeSigner(args.signer)})`);
    sender = { signer: args.signer, address };
  }
  console.log(`Action:          ${script.name} (${script.path})`);

  const isUpgrade = script.kind === "upgrade";
  // Only upgrades broadcast (the implementation deployment), and only outside dry runs.
  const broadcast = isUpgrade && !args.dryRun;

  let call;
  if (args.skipForge) {
    call = readReturnedCallFromBroadcast(script, ctx.chainId);
  } else {
    if (isUpgrade) fullBuildForUpgrade(script);
    call = runForgeScript({
      script,
      args: args.scriptArgs,
      rpcUrl: args.rpcUrl,
      safeAddress: ctx.safeAddress,
      flags: [
        // `Upgrades.prepareUpgrade` runs the OpenZeppelin storage-layout validation through FFI.
        ...(isUpgrade ? ["--ffi"] : []),
        ...(broadcast
          ? ["--broadcast", ...(args.verify ? ["--verify"] : []), ...forgeWalletFlags(sender!.signer, sender!.address)]
          : []),
        ...args.forgeExtra,
      ],
      broadcast,
      chainId: ctx.chainId,
    });
  }

  if (isUpgrade) {
    const abi = parseAbi(["function upgradeToAndCall(address newImplementation, bytes data)"]);
    console.log("Implementation: ", decodeFunctionData({ abi, data: call.data }).args[0]);
  }

  await proposeSafeCall(
    ctx,
    {
      ...call,
      origin: `WERK: ${script.name}`,
      // A dry-run upgrade only simulated the deployment: the new implementation has no code to call.
      skipSimulation: isUpgrade && args.dryRun && !args.skipForge,
    },
    sender,
  );
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});

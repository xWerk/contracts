// Runs the Solidity scripts behind `safe:propose` and reads the call `(to, data)` they return.

import { spawnSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { Address, getAddress, Hex, isHex } from "viem";

// Actions are `<contract>/<action>.s.sol` files; other `.sol` files there are shared helpers.
const ACTIONS_DIR = "script/safe/actions";

export type ProposalScript = {
  // Name used on the command line: the path under ACTIONS_DIR without `.s.sol`, e.g. `module-keeper/add-to-allowlist`.
  name: string;
  // `upgrade` scripts (inheriting `SafeUpgradeScript`) also broadcast the implementation deployment.
  kind: "action" | "upgrade";
  path: string;
  contract: string;
};

export type ReturnedCall = { to: Address; data: Hex };

export function listProposalScripts(): ProposalScript[] {
  const scripts = readdirSync(ACTIONS_DIR, { recursive: true, encoding: "utf8" })
    .filter((file) => file.endsWith(".s.sol"))
    .sort()
    .map((file): ProposalScript => {
      const path = join(ACTIONS_DIR, file);
      const match = readFileSync(path, "utf8").match(/^contract (\w+) is (\w+)/m);
      if (!match) throw new Error(`${path}: no \`contract <Name> is <SafeScript base>\` found`);
      const [, contract, base] = match;
      return { name: file.slice(0, -".s.sol".length), kind: base === "SafeUpgradeScript" ? "upgrade" : "action", path, contract };
    });
  const contracts = new Set(scripts.map((s) => s.contract));
  if (contracts.size !== scripts.length) throw new Error(`Duplicate contract names in ${ACTIONS_DIR}`);
  return scripts;
}

// Forge names broadcast folders after the script file only (`upgrade.s.sol`), so each contract folder gets its
// own broadcast root: `payment-module/upgrade` and `station-registry/upgrade` must not share `run-latest.json`.
function broadcastRoot(script: ProposalScript): string {
  return join("broadcast", "safe", dirname(script.name));
}

// Upgrades deploy with the same profile as the deterministic deployments (optimizer + via-IR). The
// OpenZeppelin validator reads build info from FOUNDRY_OUT (default `out/`), so point it at the optimized
// output: the build that is actually deployed.
function forgeEnv(script: ProposalScript): NodeJS.ProcessEnv {
  const env = { ...process.env, FOUNDRY_BROADCAST: broadcastRoot(script) };
  return script.kind === "upgrade" ? { ...env, FOUNDRY_PROFILE: "optimized", FOUNDRY_OUT: "out-optimized" } : env;
}

function forge(args: string[], env: NodeJS.ProcessEnv, captureStdout = false): string {
  console.log(`\n> forge ${args.join(" ")}\n`);
  const result = spawnSync("forge", args, {
    stdio: ["inherit", captureStdout ? "pipe" : "inherit", "inherit"],
    encoding: "utf8",
    env,
    // `forge script --json` output includes full traces, well over Node's 1 MiB default.
    maxBuffer: 256 * 1024 * 1024,
  });
  if (result.error) throw result.error;
  // The revert reason is printed by forge on stderr, which goes to the terminal.
  if (result.status !== 0) throw new Error(`forge ${args[0]} exited with code ${result.status} (see the error above)`);
  return result.stdout ?? "";
}

// The OpenZeppelin validator needs exactly one build info, from a full compilation. Upgrades therefore start
// from `forge clean` (removes `out-optimized/` and `cache/`) and a full build, which `forge script` reuses.
export function fullBuildForUpgrade(script: ProposalScript): void {
  forge(["clean"], forgeEnv(script));
  forge(["build"], forgeEnv(script));
}

export type ForgeScriptParams = {
  script: ProposalScript;
  args: string[];
  rpcUrl: string;
  safeAddress: Address;
  // Extra `forge script` flags (ffi, broadcast, wallet, verification, user extras).
  flags: string[];
  // Broadcasts keep the terminal (Ledger / keystore prompts) and their result is read from the broadcast
  // file; other runs print JSON, parsed here.
  broadcast: boolean;
  chainId: number;
};

export function runForgeScript(params: ForgeScriptParams): ReturnedCall {
  const { script } = params;
  const args = [
    "script",
    `${script.path}:${script.contract}`,
    "--sig",
    "run",
    ...params.args,
    "--rpc-url",
    params.rpcUrl,
    ...params.flags,
    ...(params.broadcast ? [] : ["--json"]),
  ];
  const stdout = forge(args, { ...forgeEnv(script), SAFE_ADDRESS: params.safeAddress }, !params.broadcast);

  if (params.broadcast) return readReturnedCallFromBroadcast(script, params.chainId);

  // `--json` prints one JSON object per line; the script result is the one with `returns`.
  const output = stdout
    .split("\n")
    .filter((line) => line.startsWith("{"))
    .map((line) => JSON.parse(line) as { success?: boolean; logs?: string[]; returns?: ScriptReturns })
    .find((line) => line.returns !== undefined);
  if (!output || output.success === false) throw new Error("forge script failed (see the error above)");
  for (const log of output.logs ?? []) console.log(log);
  return parseReturnedCall(output.returns, "forge script --json output");
}

type ScriptReturns = Record<string, { value: string } | undefined>;

function parseReturnedCall(returns: ScriptReturns | undefined, source: string): ReturnedCall {
  const to = returns?.to?.value;
  const data = returns?.data?.value;
  if (!to || !data || !isHex(data)) throw new Error(`No (to, data) return values found in ${source}`);
  return { to: getAddress(to), data };
}

// Reads the call returned by the latest broadcast run of `script` on `chainId`.
export function readReturnedCallFromBroadcast(script: ProposalScript, chainId: number): ReturnedCall {
  const file = script.name.split("/").pop() + ".s.sol";
  const path = resolve(broadcastRoot(script), file, String(chainId), "run-latest.json");
  const broadcast = JSON.parse(readFileSync(path, "utf8")) as { returns?: ScriptReturns };
  return parseReturnedCall(broadcast.returns, path);
}

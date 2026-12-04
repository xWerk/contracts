// Runs the Solidity scripts behind `safe:propose` and reads the call `(to, data)` they return.

import { spawnSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { Address, getAddress, Hex, isHex } from "viem";

// `actions/` scripts only compute the call; `upgrades/` scripts also broadcast the implementation deployment.
const SCRIPT_DIRS = { action: "script/safe/actions", upgrade: "script/safe/upgrades" } as const;

export type ProposalScript = {
  // Name used on the command line: the contract name without the `Safe` prefix.
  name: string;
  kind: keyof typeof SCRIPT_DIRS;
  path: string;
  contract: string;
};

export type ReturnedCall = { to: Address; data: Hex };

export function listProposalScripts(): ProposalScript[] {
  return (Object.keys(SCRIPT_DIRS) as ProposalScript["kind"][]).flatMap((kind) => {
    const dir = SCRIPT_DIRS[kind];
    if (!existsSync(dir)) return [];
    return readdirSync(dir)
      .filter((file) => file.startsWith("Safe") && file.endsWith(".s.sol"))
      .map((file) => {
        const contract = file.slice(0, -".s.sol".length);
        return { name: contract.slice("Safe".length), kind, path: `${dir}/${file}`, contract };
      });
  });
}

// Upgrades deploy with the same profile as the deterministic deployments (optimizer + via-IR). The
// OpenZeppelin validator reads build info from FOUNDRY_OUT (default `out/`), so point it at the optimized
// output: the build that is actually deployed.
function forgeEnv(script: ProposalScript): NodeJS.ProcessEnv {
  return script.kind === "upgrade"
    ? { ...process.env, FOUNDRY_PROFILE: "optimized", FOUNDRY_OUT: "out-optimized" }
    : process.env;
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

// Reads the call returned by the latest broadcast run from `broadcast/<script>/<chainId>/run-latest.json`.
export function readReturnedCallFromBroadcast(script: ProposalScript, chainId: number): ReturnedCall {
  const path = resolve("broadcast", `${script.contract}.s.sol`, String(chainId), "run-latest.json");
  const broadcast = JSON.parse(readFileSync(path, "utf8")) as { returns?: ScriptReturns };
  return parseReturnedCall(broadcast.returns, path);
}

// Safe signer backed by Foundry's wallet support: a Ledger (`--ledger`) or a `cast wallet` keystore
// (`--account`). The private key never leaves the device / keystore; `cast` does all the signing.

import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Address, getAddress, Hex, isHex } from "viem";

export type Signer = { kind: "ledger"; hdPath?: string } | { kind: "account"; name: string };

export function describeSigner(signer: Signer): string {
  if (signer.kind === "account") return `keystore "${signer.name}"`;
  return `Ledger${signer.hdPath ? ` (${signer.hdPath})` : ""}`;
}

// Wallet flags for `cast wallet address` / `cast wallet sign`.
function castWalletFlags(signer: Signer): string[] {
  if (signer.kind === "account") return ["--account", signer.name];
  return ["--ledger", ...(signer.hdPath ? ["--mnemonic-derivation-path", signer.hdPath] : [])];
}

// Wallet flags for `forge script` (multi-wallet options use the plural flag name).
export function forgeWalletFlags(signer: Signer, sender: Address): string[] {
  if (signer.kind === "account") return ["--account", signer.name, "--sender", sender];
  return [
    "--ledger",
    ...(signer.hdPath ? ["--mnemonic-derivation-paths", signer.hdPath] : []),
    "--sender",
    sender,
  ];
}

// Runs `cast` with stdin/stderr attached to the terminal (keystore password prompts, Ledger
// messages) and returns its trimmed stdout.
function runCast(args: string[]): string {
  const result = spawnSync("cast", args, {
    stdio: ["inherit", "pipe", "inherit"],
    encoding: "utf8",
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    throw new Error(`cast ${args[0]} ${args[1]} failed with exit code ${result.status}`);
  }
  return result.stdout.trim();
}

export function getSignerAddress(signer: Signer): Address {
  return getAddress(runCast(["wallet", "address", ...castWalletFlags(signer)]));
}

// Signs EIP-712 typed data with `cast wallet sign --data`. For a Safe transaction the digest is the
// `safeTxHash`, so the resulting 65-byte signature (v = 27/28) is accepted by the Safe as-is.
export function signTypedData(signer: Signer, typedData: unknown): Hex {
  const dir = mkdtempSync(join(tmpdir(), "werk-safe-"));
  const file = join(dir, "typed-data.json");
  try {
    writeFileSync(file, JSON.stringify(typedData));
    const signature = runCast(["wallet", "sign", ...castWalletFlags(signer), "--data", "--from-file", file]);
    if (!isHex(signature) || signature.length !== 132) {
      throw new Error(`Unexpected signature from cast: ${signature}`);
    }
    return signature;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

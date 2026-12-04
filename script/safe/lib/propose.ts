import Safe, { generateTypedData } from "@safe-global/protocol-kit";
import SafeApiKit from "@safe-global/api-kit";
import { OperationType } from "@safe-global/types-kit";
import { Address, createPublicClient, getAddress, hashDomain, hashStruct, Hex, http, PublicClient, recoverAddress } from "viem";
import { describeSigner, Signer, signTypedData } from "./signer.ts";

export type SafeContext = {
  chainId: number;
  safeAddress: Address;
  publicClient: PublicClient;
  protocolKit: Safe;
  apiKit: SafeApiKit;
};

export type Sender = { signer: Signer; address: Address };

// Read-only Safe context. The chain id comes from the RPC so the Safe, the Transaction Service and the
// broadcast files always refer to the same chain.
export async function createSafeContext(rpcUrl: string, safeAddress: Address): Promise<SafeContext> {
  const apiKey = process.env.SAFE_API_KEY;
  if (!apiKey) throw new Error("Missing required env: SAFE_API_KEY");

  const publicClient = createPublicClient({ transport: http(rpcUrl) });
  const chainId = await publicClient.getChainId();
  const protocolKit = await Safe.init({ provider: rpcUrl, safeAddress });
  const apiKit = new SafeApiKit({ chainId: BigInt(chainId), apiKey });
  return { chainId, safeAddress, publicClient, protocolKit, apiKit };
}

export async function assertSafeOwner(ctx: SafeContext, address: Address): Promise<void> {
  if (!(await ctx.protocolKit.isOwner(address))) {
    throw new Error(`${address} is not an owner of the Safe ${ctx.safeAddress} on chain ${ctx.chainId}`);
  }
}

// Builds a single-call Safe transaction, simulates it from the Safe, signs its EIP-712 typed data with the
// sender's Ledger / keystore and proposes it to the Safe Transaction Service. Without a sender (dry run) it
// stops after printing the transaction.
export async function proposeSafeCall(
  ctx: SafeContext,
  call: { to: Address; data: Hex; origin: string; skipSimulation?: boolean },
  sender?: Sender,
): Promise<void> {
  if (call.skipSimulation) {
    console.log("Simulation:      skipped");
  } else {
    try {
      await ctx.publicClient.call({ account: ctx.safeAddress, to: call.to, data: call.data });
    } catch (err) {
      throw new Error(`The call reverts when executed by the Safe ${ctx.safeAddress}:\n${String(err)}`);
    }
    console.log("Simulation:      ok (eth_call from the Safe)");
  }

  // Queue after any transaction already pending in the Transaction Service instead of replacing it.
  const nonce = Number(await ctx.apiKit.getNextNonce(ctx.safeAddress));
  const safeTransaction = await ctx.protocolKit.createTransaction({
    transactions: [{ to: call.to, value: "0", data: call.data, operation: OperationType.Call }],
    options: { nonce },
  });
  const safeTxHash = (await ctx.protocolKit.getTransactionHash(safeTransaction)) as Hex;

  const typedData = generateTypedData({
    safeAddress: ctx.safeAddress,
    safeVersion: ctx.protocolKit.getContractVersion(),
    chainId: BigInt(ctx.chainId),
    data: safeTransaction.data,
  });
  // The two hashes a Ledger shows when blind-signing EIP-712. viem's helpers are typed per schema, hence `any`.
  const { domain, types, message } = typedData as any;
  const domainHash = hashDomain({ domain, types });
  const messageHash = hashStruct({ data: message, primaryType: "SafeTx", types });

  console.log("Safe:           ", ctx.safeAddress);
  console.log("Chain id:       ", ctx.chainId);
  console.log("To:             ", call.to);
  console.log("Calldata:       ", call.data);
  console.log("Nonce:          ", nonce);
  console.log("Domain hash:    ", domainHash);
  console.log("Message hash:   ", messageHash);
  console.log("safeTxHash:     ", safeTxHash);

  if (!sender) {
    console.log("\nDry run — not signing or proposing.");
    return;
  }

  console.log(`\nSign with ${describeSigner(sender.signer)} (${sender.address}).`);
  console.log("Check that the domain and message hashes shown on the device match the ones above.\n");
  const signature = signTypedData(sender.signer, typedData);

  // Proves the signature is over this exact `safeTxHash` and from the expected owner.
  const recovered = getAddress(await recoverAddress({ hash: safeTxHash, signature }));
  if (recovered !== sender.address) {
    throw new Error(`Signature recovers to ${recovered}, expected ${sender.address}`);
  }

  await ctx.apiKit.proposeTransaction({
    safeAddress: ctx.safeAddress,
    safeTransactionData: safeTransaction.data,
    safeTxHash,
    senderAddress: sender.address,
    senderSignature: signature,
    origin: call.origin,
  });

  console.log("Proposed Safe tx:", safeTxHash);
  console.log("Pending in the Safe Transaction Service — the other owners can confirm it in the Safe UI.");
}

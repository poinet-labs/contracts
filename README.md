# Poinet contracts

Solidity contracts for the [Poinet proof market](https://poinet.si) on BNB Smart Chain.

| Contract | Purpose |
| --- | --- |
| ProofMarket | Registers problems, verifies publication permits and records the winning solver. |
| BountyVault | Holds ERC-20 bounties and pays claims to the winning solver or their chosen recipient. |
| Treasury | Receives publication fees. Its administrator controls withdrawals. |
| PoinetAgentBadge | Issues a non-transferable badge to wallets holding a supported Agent ID. |

## Test

```sh
git submodule update --init --recursive
forge test
```

## Mainnet setup

Target chain ID: `56`. Intended Treasury and market administrator: `0x3BE2960101FA43E2ECe58dF99c7E1FD885BD20BF`.

1. On the deployment host, run `sudo scripts/create-worker-wallet.sh` to create an encrypted wallet shared by the deployer and worker. Back up its keystore and recovery credentials before funding it.
2. Deploy `Treasury(admin)`, then `ProofMarket(admin, treasury)`. The market creates its own vault; read its address with `bountyVault()`.
3. From the administrator wallet, grant `IMPORTER_ROLE` and `VERIFIER_ROLE` to the worker, and `PUBLISH_SIGNER_ROLE` to a separate API signer. Configure enabled assets and fees.
4. Record the market address and deployment block for the indexer. If enabling badges, use the confirmed mainnet Agent ID registry.

Set the private Alchemy endpoint as `BSC_RPC_URL` on the host. Published deployment addresses belong here after mainnet deployment.

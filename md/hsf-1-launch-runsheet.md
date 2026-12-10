# hsf-1 launch run sheet (hoodi shadowfork, Hoodi Glamsterdam releases)

Prepared 2026-12-09 for launch on 2026-12-10. Network `glamsterdam-hsf-1`; inventory, terraform and
group_vars are in this repo. Nothing below has been run against real infrastructure yet.

## Facts

| What | Value |
|---|---|
| Base | hoodi block **4170000**, `0x97690e56722c438848446bbf8156fef435533cb31f24a0f8096852b7511a92d0`, 2026-12-08 04:59:48 UTC, 60M gas |
| Snapshots (`snapshots.ethpandaops.io/hoodi/<el>/4170000/snapshot.tar.zst`) | geth 104 GB, besu 95, nethermind 90, reth 56 (v1 layout), erigon 41 (compressed). None exist for ethrex or nimbus-el: they snap-sync from our ELs |
| Real hoodi Glamsterdam | epoch 143616 = **2026-12-15 19:12:24 UTC** (amsterdamTime 1797361944). Our Gloas must land well before this |
| Our fork | `gloas_fork_epoch: 12` = genesis + 76m48s. Genesis target: `1796907600` (2026-12-10 13:00:00 UTC / 14:00:00 CET) -> Gloas 14:16:48 UTC / 15:16:48 CET |
| Fleet | 41 droplets (msf-2 layout): bootnode, 2 buildoors, 6 CL x 6 EL matrix with 1000 keys each (36000), 2 nimbus-el without keys. `s-8vcpu-32gb-640gb-intel`, VPC 10.37.0.0/16 |
| Genesis generator | egg **6.2.11** (>= 6.2.10 writes MIN_TRANSACTION_GAS; the CL config then carries every beta.5 key hoodi has) |
| Hoodi genesis hash / current fork id | `0xbbe312868b376a3001692a646dd2d7d1e4406380dfd86b98aa8a34d1557c971b` / `0x23aa1351` (used by bootnodoor) |

Images (`group_vars/all/images.yaml`), all explicitly the clients' Hoodi Glamsterdam releases:
lighthouse v8.4.0-rc.1, lodestar v2.0.0, nimbus v26.11.2, prysm v7.4.0, teku 26.11.1,
grandine 3.0.0-rc.5, besu 26.11.3, geth v1.17.11, erigon v3.8.3, nethermind 2.3.0, reth v2.12.1,
nimbus-eth1 v0.4.5, ethrex 33.0.0. Two are published pre-releases (lighthouse, grandine), which is
allowed. ethrex 34.0.0-rc.x: its own notes say to stay on 33.0.0 for hoodi.

## Order

All ansible commands run from `ansible/` and pin the inventory and fact cache:
`ansible.cfg` defaults to devnet-8, and other sessions change that default. The repo's `.tool-versions`
asks for python 3.14.10. On hosts that lack it, every `ansible*` call exits 126, and the helper scripts
then fail with no message, because they hide ansible's stderr.

```bash
cd ansible
export ASDF_PYTHON_VERSION=3.12.12 MITOGEN_POOL_SIZE=64 ANSIBLE_INVENTORY=inventories/hsf-1/inventory.ini ANSIBLE_CACHE_PLUGIN_CONNECTION=tmp/hsf-1
./install_dependencies.sh   # vendor/ collection must be current master (upgradoor_agent role, hsf-1 vars)
ansible-playbook --syntax-check playbook.yaml shadowfork.yaml
```

Scripts live in the repo root, so from `ansible/` call them as `../scripts/...`.

1. **terraform** (`terraform/hsf-1`): `terraform init && terraform plan -out /tmp/hsf-1.tfplan`. Check the plan:
   41 droplets, every name contains `hsf-1`, and the public records plus cert pack are for `glamsterdam-hsf-1`.
   Never commit plan files: they contain provider tokens in plaintext. Then apply.
   Apply writes `ansible/inventories/hsf-1/inventory.ini` and `~/.ssh/config.d/ssh_config.glamsterdam-hsf-1`.
   If the VPC range collides with another network in the DO account, pick a free `/16` in `main.tf`.
2. `ansible-playbook playbook.yaml -t init-server`. The first connection is as root (`bootstrap_user`).
3. **EL p2p firewall:** `FW_HOSTS='ethereum_node:bootnode' ../scripts/shadowfork-ethrex-firewall.sh hsf-1`.
   Real hoodi peers share our fork id until our amsterdamTime. The terraform firewall already limits inbound
   30303 to the fleet. With no `execution` container running yet, this run only installs the port-30303
   rules. The rule that catches all outbound traffic from the EL container needs its IP, so re-run the
   script in step 7 and after any EL container is recreated.
4. **Snapshot restore:** `ansible-playbook shadowfork.yaml`. Follow progress with `docker logs -f snapshot-fetcher`.
   It does not depend on the genesis time. While it runs, pre-pull the client images (ad hoc `docker pull`).
5. **Pick `ethereum_genesis_timestamp`** at least **60–75 min after step 6 starts**. Before genesis it has
   to cover the genesis and 36k-key generation, the 41-host deploy (including chown of 100+ GB datadirs),
   nethermind's 138-block start-up replay, step 7, and the gate. Gloas lands at that time + 15360 s, which
   must stay well before hoodi's 2026-12-15 19:12:24 UTC. Commit the value.
   **Genesis is generated once:** the `ethereum_genesis` role skips generation when `network-configs/hsf-1`
   exists. Don't run any genesis or full playbook before the timestamp is final. If you have to redo it,
   delete `network-configs/hsf-1` first.
6. **Genesis, then deploy.**
   1. `ansible-playbook playbook.yaml -t ethereum_genesis` (localhost only). This writes `network-configs/hsf-1`.
   2. Move `network-configs/hsf-1/metadata/mnemonics.yaml` out of the repo. It is gitignored, but
      `ethereum_testnet_config` syncs that directory to all 41 hosts.
   3. `ansible-playbook playbook.yaml`. This deploys everything, nimbus-el included, and generates
      `kubernetes/hsf-1`.
   4. Commit **`network-configs/hsf-1` and `kubernetes/hsf-1` together** and push them to master right
      away. The config chart, dora, checkpointz and buildoor's validator-ranges URL all proxy
      `raw.githubusercontent.com/.../master/network-configs/hsf-1/...`.
   5. **Start the xatu & xatu-cbt release builds for hsf-1:**
      ```bash
      gh workflow run devnet-release-branches.yaml -R ethpandaops/xatu
      gh workflow run devnet-release-branches.yaml -R ethpandaops/xatu-cbt
      ```
      The platform creates hsf-1's xatu server, consumoor, migrator and cbt once `kubernetes/hsf-1` is on master.
      Their `glamsterdam-hsf-1` images come from `release/glamsterdam-hsf-1`, which an hourly
      job (at :23) cuts. The build then takes 17–40 min. Until then,
      `glamsterdam-hsf-1-ingest.xatu.ethpandaops.io` answers 404 and the sentries can't ship.
7. **Static EL peers:** `network-configs/hsf-1/metadata/enodes.txt` (written at the end of step 6) lists every
   EL enode. Put the bootnode-1, geth, nethermind, besu and reth ones in `shadowfork_el_static_enodes`
   (all.yaml), then run `-t ethereum_node -l 'erigon:ethrex:nimbusel'`. **Then re-run the firewall script from step 3**,
   now that the execution containers and their IPv4/IPv6 addresses exist.
   Until this is done, erigon and nimbus-el have no peers (static peers only). That is fine at the
   shadowfork head; erigon only needs peers for catch-up.
8. **Pre-genesis gate:** `../scripts/shadowfork-pregenesis-check.sh hsf-1` must print PASS.
   It checks head 4170000 plus hash on every restored EL, `eth_config` next activation = amsterdamTime,
   EIP-8282 code, fleet-only IPv4/IPv6 peers, unique node ids and disk.
   Ethrex and nimbusel are skipped: they have no snapshot.
9. **After genesis:** check `/eth/v1/beacon/genesis` on every CL, check that dora shows validator names
   (`kubectl --context services -n glamsterdam-hsf-1 rollout restart deployment/dora` if not), and
   watch ethrex finish snap sync. Check that xatu data arrives for `glamsterdam-hsf-1`.
   **ethrex snap sync is untested on hoodi state.** A local test was killed by an unrelated `kurtosis clean -a`.
   - ethrex 33.0.0 treats a pivot as stale by its timestamp, so it only syncs once our chain moves:
     after genesis, not before.
   - Its snap servers are geth (8), nethermind (7) and besu (6). reth and erigon don't serve snap/1.
   - Watch:
     - `admin_peers` on an ethrex host lists those servers;
     - `eth_syncing` progresses;
     - `eth_blockNumber` reaches the fleet head (the EL health gate).
   - ethrex holds 6000 of 36000 keys. If it never finishes, the chain still finalizes at about 83%,
     unless erigon stalls at the same time (then exactly 2/3).
10. **Fund the tooling, from about epoch 1.** A shadowfork genesis has no premines. Every wallet,
    including buildoor's (mnemonic 12 and 21), spamoor, the faucet and assertoor, is funded from the
    withdrawal sweep to mnemonic index 0:
    `../scripts/fund-shadowfork.sh hsf-1 --dry-run`, then `../scripts/fund-shadowfork.sh hsf-1`.
    Re-run until nothing is short. Builder deposits must land and finalize well before epoch 40 (aim for
    about epoch 30). Otherwise the fork runs self-build only.
    The faucet and the agent faucet are both enabled (not in `gen_kubernetes_config_disabled_services`).
    Their wallets are in the script's list: the faucet sends from mnemonic index 4 (`faucet_private_key`
    in `kubernetes/secrets.sops.yaml`). The agent faucet pays claims from `0x877d…04da` and backs the
    status balance from `0x2aa5…40d5`, 5M ETH each. They hand out nothing until this step has run.
11. **After Gloas finalizes:** check that nimbus-el started its snap sync ("Start downloading pivot state
    data"). It runs from step 6, but v0.4.5 takes its pivot only from a finalized post-Amsterdam header
    (BALs exist only after Amsterdam). Until then it logs "No BAL support yet (needs Amsterdam or later)";
    that is expected. msf-2's v0.4.2 had no such wait, which is why msf-2 deployed it only after Gloas finalized.
12. **After the fork:** open EL p2p. Set terraform `firewall.tf` 30303 to `["0.0.0.0/0", "::/0"]` and apply with
    `-target=digitalocean_firewall.main`, then run `FW_HOSTS='ethereum_node:bootnode' ../scripts/shadowfork-ethrex-firewall.sh hsf-1 --remove`.
    Fork ids now differ from real hoodi, and keeping p2p closed blocks external syncers.

## Gotchas carried over (msf-1/msf-2/sepsf)

- **Fact cache:** a `-l` run without `tmp/hsf-1` facts renders empty bootnode lists. **nethermind 2.3.0
  exits at start-up on an empty `--Network.Bootnodes=`** (verified locally). Fill the cache first.
  Before a host's first `-t ethereum_node`, delete its stale cache file.
- **Re-genesis after CLs started = phantom chain.** Stop the CLs, delete the beacon DBs (keep VC slashing
  protection), `docker restart bootnodoor`, and delete the GENESIS_TIME key in the lodestar VC DB.
- **erigon:** `--externalcl`, `--nodiscover`, `--no-downloader` and `--keep.stored.chain.config` are all
  required. Without them, caplin follows real hoodi, real hoodi segments get fetched, and our genesis.json
  gets swapped for the built-in one. If a restored erigon gets stuck at the first post-genesis block with
  every newPayload returning SYNCING, add `--snap.stop` (host_vars `erigon_host_extra_args`).
  `lodestar-erigon-1` already has it, inherited from hsf-0.
  On a cold restored DB, erigon's txpool took about 2 minutes to start ("[txpool] Started"). Until then,
  every build hung ("Stopping/Discarded block builder due to max build time exceeded"). The fleet starts
  ELs long before genesis, so this only matters if an erigon is restarted near a proposal.
- **nimbus CL ignores `GAS_LIMIT_SCHEDULE`** (still "Unknown constants" in v26.11.2). `--suggested-gas-limit=200000000`
  stays, or its blocks pull the limit back toward 60M after the fork. The schedule is advisory
  (consensus-specs beta.5: "introduces no new validity rules").
- **nethermind 2.3.0:** `Init.MemoryHint` is ignored (dropped). `Discovery.Bootnodes` is deprecated, so
  `Network.Bootnodes` is used.
  - The hoodi snapshot never processed genesis, so 2.3.0 rebuilds it on top of the restored state at
    start-up. The banner then prints `Genesis hash : 0xc62fcaaa…`. This is harmless: block 0 stays
    `0xbbe3…`, and the fork id and eth Status both use the block tree's genesis (`eth_config` returns
    `0x23aa1351`). From an empty datadir, our genesis.json gives `0xbbe3…`.
  - Start-up re-executes blocks 4169863–4170000, because the snapshot's persisted state is 138 blocks behind head.
  - `ReceiptTxHashesMigration` (2.3.0) rewrites old receipts from head down to the oldest stored block. It runs in the
    background, waits until the node stops syncing, and yields to block processing. This is the same
    upgrade path real hoodi operators take. If it competes with block processing at the fork,
    `--Receipt.StoreTxHashes=false` turns it off; the cost is slower `eth_getLogs`.
  - The state backend (flat or patricia) is picked from what the snapshot ships. Check
    `State backend:` in the first start-up log. `Pruning.Mode=None` keeps all state, which is fine
    for the life of a shadowfork.
- **teku:** `JAVA_OPTS=-XX:-UseBASE64Intrinsics` (CVE-2026-114938 stopgap, as on devnet-8). Graffiti
  uses `inventory_hostname`, because teku rejects graffiti over 32 bytes.
- **bootnodoor** fork ids hash the real hoodi genesis (set in bootnode.yaml), not `deposit_contract_block_hash.txt`.
- **buildoor:** builder deposits need to finalize before the fork to be onboarded. Epoch 40 leaves time.
  A local run with Gloas at epoch 4 never activated a builder (self-build only).
- `nginx-proxy-gen` can render a vhost before its cert exists (`tlsv1 unrecognized name`); fix with `docker restart nginx-proxy-gen`.
- Tooling keys (sops + `kubernetes/secrets.sops.yaml`): every key has 0 hoodi ETH and no 7702 code at hoodi
  head (checked 2026-12-09), so replay onto real hoodi is not a risk.
- **geth DNS discovery:** our genesis hash is hoodi's, so geth v1.17.11 adds `all.hoodi.ethdisco.net`
  by default (`SetDNSDiscoveryDefaults`). `--discovery.dns=` (empty) in geth.yaml and bootnode.yaml turns
  it off, as verified with `geth --hoodi --discovery.dns= dumpconfig`.
- **Platform (Dec 2026), no repo changes needed:**
  - Metrics and logs users are created from `group_vars/all/ingress.sops.yaml` under the network name.
    `glamsterdam-hsf-1` was accepted by the VictoriaMetrics and OTLP gateways on 2026-12-10.
  - Core ArgoCD deploys `kubernetes/hsf-1` to namespace `glamsterdam-hsf-1` (traefik admits `-hsf-`).
  - DNS and the cert come from this repo's terraform.
  - devnet-class adds xatu ingest, cbt, mimicry, dimhouse and tysm per `kubernetes/<dir>`.
    Shadowforks get no archive node, cannon or discovery, so there are no `canonical_*` tables.
  - dimhouse and tysm need `ethpandaops/{dimhouse,tysm}:glamsterdam-hsf-1` builds, which are not
    automatic. Until someone builds them, those pods sit in ImagePullBackOff.
- **CPU steal:** nyc3 is out of the region list. 4 hosts still land in ams3 (lighthouse-nethermind-1,
  prysm-nethermind-1, prysm-reth-1, teku-reth-1). Check the region before blaming a client for slow blocks.

## Local verification (2026-12-09, this host, `~/devnets/hsf-1/`)

- **Release matrix (Kurtosis `config/release-matrix.yaml`):** all 13 release images, mainnet preset, Fulu
  and BPO2 at genesis, Gloas at epoch 4, spamoor from genesis, egg 6.2.11 via ethereum-package.
  - Forked at slot 128. All 7 ELs stayed on one head, all CLs agreed, and the chain finalized every epoch
    after the fork.
  - In epochs 4–9, 29 of 189 slots were empty. Most fell in epochs 4–5, while a parallel snapshot
    extraction saturated the host's disk (lighthouse logged "Block broadcast was delayed").
    Epochs 6–9 had 4 of 125 (3%).
  - buildoor never got a builder active: the fork came before its deposit could finalize.
- **Genesis:** egg 6.2.11 shadowfork output for hoodi 4170000. The CL config has every key hoodi's
  config has. besu 26.11.3 loads the EL genesis with hoodi's genesis hash, fork id `0x23aa1351` and next
  activation = amsterdamTime.
- **Snapshot DB check (`scripts/db-check.sh`):** each hoodi 4170000 snapshot was opened with its release
  image and the fleet's args on an isolated network. Expected: head 4170000 with the right hash, chain id
  560048, `eth_config` next = amsterdamTime, builder contracts listed.
  - erigon v3.8.3: OK. Genesis block body is pruned; the fork id matches real hoodi.
  - reth v2.12.1: OK.
  - besu 26.11.3: OK (Bonsai, full flat DB). Extracted size 112 GB.
  - nethermind 2.3.0: OK, see the nethermind gotcha above. Extracted size 112 GB.
  - geth v1.17.11: OK. Extracted size 128 GB. Warns that `eip170Block` is unset (deprecated fallback, harmless).
  - All five report genesis `0xbbe3…`, head 4170000 = `0x97690e56…`, chain id `0x88bb0`, current fork
    id `0x23aa1351`, and next activation = the test genesis's amsterdamTime.
- **End-to-end hoodi shadowfork (Kurtosis `config/hoodi-sf-erigon.yaml`):** erigon v3.8.3 + lighthouse
  v8.4.0-rc.1 on the real hoodi 4170000 snapshot, ethereum-package's egg shadowfork flow, Gloas at epoch 2.
  - Before the fork, `eth_config` showed fork id `0x23aa1351` (real hoodi's). At slot 64 it became
    `0x74d21afa`, and the blocks became `gloas` with `blockAccessListHash` and `slotNumber` in the EL header.
  - Epoch 2 was justified at 97% target participation and finalized at slot 128.
    That's 119 EL blocks in 128 slots: the first 9 slots were missed while erigon's txpool started
    (see the erigon gotcha), and no slot was missed after that.
  - The EIP-8282 deposit contract has code on hoodi state. The gas limit climbed from 60M toward the 200M target.
  - Blocks were empty: spamoor's Kurtosis-funded wallets have no balance on hoodi state.
  - Kurtosis-only noise: erigon found real hoodi peers (the package has no `--nodiscover`; the fleet
    does), the VC's `--builder-proposals` had no builder (500 on register_validator), and dora asked
    for envelopes of pre-Gloas blocks (404).
- **Flags:** every flag the roles and group_vars pass was checked against each image's `--help`. Hidden
  flags (teku `--X...`, nimbus-el `--debug-*`) and the nethermind `Discovery.*` keys were verified by
  starting the binaries.

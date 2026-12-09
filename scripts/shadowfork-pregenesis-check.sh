#!/usr/bin/env bash
# Pre-genesis gate for a shadowfork: run after playbook.yaml started the ELs and before the
# CL genesis time. Exits non-zero if any check fails; every line says which host and why.
#   genesis.json: alloc keys 0x, request contract addresses, only the expected fork keys
#   per EL host (except nimbusel):  head == shadowfork_head_height (else shadowfork_height) with the SHADOW_FORK_FILE hash, eth_config
#                 next (or current) activation == amsterdamTime, unique node id, peers only fleet IPs,
#                 /data < 85%, erigon snapshots/preverified.toml, ethrex chain-1/metadata.json
#
# Usage: scripts/shadowfork-pregenesis-check.sh <inventory dir, e.g. msf-1>
# Env:   RPC_URL_FMT  a host's RPC URL with {host} as placeholder (default: our public rpc-<host> URL)
set -euo pipefail

net="${1:?usage: $0 <inventory dir, e.g. msf-1>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
inv="$root/ansible/inventories/$net/inventory.ini"
vars="$root/ansible/inventories/$net/group_vars/all"
block_json="$root/ansible/inventories/$net/files/shadowfork_block.json"
meta="$root/network-configs/$net/metadata"
temp_block_json=""
ids=""
cleanup() {
  [ -z "$temp_block_json" ] || rm -f "$temp_block_json"
  [ -z "$ids" ] || rm -f "$ids"
}
trap cleanup EXIT
height="$(yq '.shadowfork_head_height // .shadowfork_height' "$vars/all.yaml")"
if [ ! -f "$block_json" ]; then
  # msf-2 reads SHADOW_FORK_FILE from the snapshot bucket, not the inventory
  url="$(yq '.shadowfork_snapshot_base_url + "/" + .snapshot_fetcher_network' "$vars/all.yaml")/geth/$height/_snapshot_eth_getBlockByNumber.json"
  temp_block_json="$(mktemp)"
  block_json="$temp_block_json"
  curl -fsS "$url" -o "$block_json" || { echo "error: $url not found" >&2; exit 2; }
fi
for f in "$inv" "$block_json" "$meta/genesis.json"; do [ -f "$f" ] || { echo "error: $f not found" >&2; exit 2; }; done

fail=0
bad() { echo "FAIL $*"; fail=1; }
ok() { echo "ok   $*"; }

want_hash="$(jq -r '.result.hash' "$block_json")"
want_state_root="$(jq -r '.result.stateRoot' "$block_json")"
amsterdam="$(jq -r '.config.amsterdamTime' "$meta/genesis.json")"
printf 'expect head %s %s, amsterdamTime %s\n' "$height" "$want_hash" "$amsterdam"

# --- genesis.json / CL genesis ---
jq -e '[.alloc | keys[] | select(startswith("0x") | not)] | length == 0' "$meta/genesis.json" >/dev/null \
  && ok "genesis.json alloc keys 0x-prefixed" || bad "genesis.json alloc keys without 0x (run scripts/normalize-shadowfork-genesis.py)"
# mainnet's genesis needs the request contract addresses for besu (normalize script, chain id 1
# only); hoodi's egg genesis has none and besu 26.11.3 loads it with the default predeploys.
if [ "$(jq -r '.config.chainId' "$meta/genesis.json")" = 1 ]; then
  jq -e '.config.withdrawalRequestContractAddress and .config.consolidationRequestContractAddress' "$meta/genesis.json" >/dev/null \
    && ok "genesis.json request contract addresses" || bad "genesis.json lacks withdrawal/consolidation request addresses (besu)"
fi
extra="$(jq -r '.config | keys[] | select(endswith("Time"))' "$meta/genesis.json" \
  | grep -vxE 'shanghaiTime|cancunTime|pragueTime|osakaTime|bpo1Time|bpo2Time|amsterdamTime' || true)"
[ -z "$extra" ] && ok "genesis.json fork times" || bad "genesis.json has unexpected fork times: $extra"
blobs="$(jq -r '.config.blobSchedule | keys[]' "$meta/genesis.json" | grep -vxE 'cancun|prague|osaka|bpo1|bpo2' || true)"
[ -z "$blobs" ] && ok "genesis.json blobSchedule" || bad "genesis.json has unexpected blobSchedule entries: $blobs"
cl_hash="$(cat "$meta/deposit_contract_block_hash.txt" 2>/dev/null || true)"
[ "$cl_hash" = "$want_hash" ] && ok "CL genesis builds on $want_hash" || bad "deposit_contract_block_hash.txt '$cl_hash' != block file hash"
if [ "$net" = pbt-1 ]; then
  # PBT starts from the prepared MPT head. Scheduling migration is a later gate.
  if [ -e "$meta/mnemonics.yaml" ] || [ -e "$meta/values.env" ] || [ -d "$meta/validator-keys" ]; then
    bad "PBT public metadata contains signing inputs; copy only the validated public file list"
  else
    ok "PBT public metadata excludes generator signing inputs"
  fi
  provenance="$root/ansible/inventories/pbt-1/files/genesis-input-provenance.json"
  [ "$height" = 24503958 ] && ok "PBT execution anchor height" || bad "PBT must start at 24503958"
  [ "$want_hash" = "$(jq -r '.hash' "$provenance")" ] \
    && [ "$want_state_root" = "$(jq -r '.state_root' "$provenance")" ] \
    && ok "PBT anchor hash and MPT root" || bad "PBT anchor differs from pinned provenance"
  cmp -s "$meta/genesis.json" "$root/ansible/inventories/pbt-1/files/source-genesis.json" \
    && ok "PBT preserves inherited execution genesis" || bad "PBT execution genesis changed before initial launch"
fi
fee="$(jq -r '.result.baseFeePerGas' "$block_json")"
echo "info head gasLimit $(( $(jq -r '.result.gasLimit' "$block_json") )) baseFee $(( fee )) wei"
[ $(( fee )) -lt 100000000000 ] || echo "warn baseFee >= 100 gwei: the 8282 deploy txs (100 gwei cap) wait for it to decay"

# --- per EL host, over RPC ---
user="$(sops -d --extract '["secret_nginx_shared_basic_auth"]["name"]' "$vars/all.sops.yaml")"
pass="$(sops -d --extract '["secret_nginx_shared_basic_auth"]["password"]' "$vars/all.sops.yaml")"
fmt="${RPC_URL_FMT:-}"
[ -n "$fmt" ] || fmt="https://$user:$pass@rpc-{host}.srv.glamsterdam-$net.ethpandaops.io"
fleet="$(grep -oE 'ansible_host=[0-9.]+' "$inv" | cut -d= -f2 | sort -u)"
# nimbusel has no snapshot and starts after Gloas (snap sync), so it cannot be at the head yet.
# Same for ethrex when its group_vars restore nothing (hoodi: no ethrex snapshot, it snap-syncs).
skip='!nimbusel'
[ -n "$(yq '.snapshot_fetcher_out_dir // ""' "$root/ansible/inventories/$net/group_vars/ethrex.yaml")" ] || skip="$skip:!ethrex"
hosts="$(cd "$root/ansible" && ansible -i "$inv" "ethereum_node:bootnode:$skip" --list-hosts 2>/dev/null | tail -n +2 | tr -d ' ')"
rpc() { curl -sf --max-time 15 -X POST -H 'content-type: application/json' \
  --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$2\",\"params\":$3}" "${fmt//\{host\}/$1}"; }
ids="$(mktemp)"
for h in $hosts; do
  b="$(rpc "$h" eth_getBlockByNumber '["latest",false]' || true)"
  num="$(jq -r '.result.number // empty' <<<"$b" 2>/dev/null)"; hash="$(jq -r '.result.hash // empty' <<<"$b" 2>/dev/null)"
  if [ -z "$num" ]; then bad "$h: no RPC answer"; continue; fi
  [ "$(( num ))" = "$height" ] && [ "$hash" = "$want_hash" ] && ok "$h head $height" \
    || bad "$h head $(( num )) $hash"
  if [ "$net" = pbt-1 ]; then
    state_root="$(jq -r '.result.stateRoot // empty' <<<"$b")"
    [ "$state_root" = "$want_state_root" ] && ok "$h MPT state root" || bad "$h MPT state root $state_root"
  fi
  # a post-Amsterdam snapshot (msf-2) has no next fork: amsterdam is current
  next="$(rpc "$h" eth_config '[]' | jq -r '(.result.next // .result.current).activationTime // empty' 2>/dev/null || true)"
  if [ -z "$next" ]; then echo "warn $h: no eth_config, check amsterdamTime in its startup log"
  elif [ "$(( next ))" = "$amsterdam" ]; then ok "$h eth_config next $amsterdam"
  else bad "$h eth_config next activation $(( next )) != $amsterdam"; fi
  # EIP-8282: every Amsterdam block is invalid without code at both addresses. A pre-Amsterdam
  # head may still get them from the assertoor deploy; a post-Amsterdam one must already hold them.
  for a in 0x0000bff46984e3725691fa540a8c7589300d8282 0x000064d678505ad48f8ccb093bc65613800e8282; do
    code="$(rpc "$h" eth_getCode "[\"$a\",\"latest\"]" | jq -r '.result // empty' 2>/dev/null || true)"
    if [ "${#code}" -gt 2 ]; then ok "$h code at $a"
    elif [ "$(( $(jq -r '.result.timestamp' <<<"$b") ))" -ge "$amsterdam" ]; then bad "$h: no code at $a past Amsterdam"
    else echo "warn $h: no code at $a yet (deploy before Gloas)"; fi
  done
  rpc "$h" admin_nodeInfo '[]' | jq -r --arg h "$h" '.result.id // empty | "\(.) \($h)"' >> "$ids" 2>/dev/null || true
  # An empty peer set is isolated, even though it contains no foreign addresses.
  peer_count="$(rpc "$h" net_peerCount '[]' | jq -r '.result // empty' 2>/dev/null || true)"
  if [[ "$peer_count" =~ ^0x[[:xdigit:]]+$ ]] && (( peer_count > 0 )); then
    ok "$h EL peers $(( peer_count ))"
  else
    bad "$h: no connected EL peers or net_peerCount unavailable"
  fi
  # every public IPv4 in admin_peers must be ours (private/container addresses are skipped)
  foreign="$(rpc "$h" admin_peers '[]' 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort -u \
    | grep -vE '^(10|127)\.|^172\.(1[6-9]|2[0-9]|3[01])\.|^192\.168\.' | grep -vxF "$fleet" || true)"
  [ -z "$foreign" ] && ok "$h peers fleet-only" || bad "$h non-fleet peers: $(echo $foreign)"
done
dups="$(awk '{print $1}' "$ids" | sort | uniq -d)"
answered="$(wc -l < "$ids")"; total="$(wc -w <<<"$hosts")"
if [ -n "$dups" ]; then bad "shared node ids: $(grep -F "$dups" "$ids" | awk '{print $2}' | tr '\n' ' ')"
elif [ "$answered" -lt "$total" ]; then bad "admin_nodeInfo answered by $answered/$total hosts"
else ok "node ids unique ($answered hosts)"; fi

# --- per host, on disk ---
cd "$root/ansible"
ansible -i "$inv" 'ethereum_node:bootnode' -b -o -m shell -a '
  u=$(df -P /data | awk "NR==2{print int(\$5)}"); [ "$u" -lt 85 ] && echo "disk=${u}%" || echo "BAD disk=${u}%"
  [ ! -d /data/erigon ] || { [ -f /data/erigon/snapshots/preverified.toml ] && echo erigon-preverified || echo "BAD no erigon preverified.toml"; }
  [ ! -d /data/pbt-1/erigon ] || { [ -f /data/pbt-1/erigon/snapshots/preverified.toml ] && echo pbt-erigon-preverified || echo "BAD no PBT erigon preverified.toml"; }
  [ ! -d /data/ethrex/chain-1 ] || { [ -f /data/ethrex/chain-1/metadata.json ] && echo ethrex-metadata || echo "BAD no ethrex metadata.json"; }' 2>/dev/null \
  | sed -nE 's/^([^ ]+) \| [A-Z]+.*\(stdout\) (.*)$/\1 \2/p; t; s/^([^ ]+) \| (FAILED|UNREACHABLE).*/\1 BAD \2/p' \
  > "$ids.disk" || true
while read -r h rest; do
  case "$rest" in *BAD*) bad "$h $rest";; *) ok "$h $rest";; esac
done < "$ids.disk"
rm -f "$ids.disk"

[ "$fail" = 0 ] && echo "PASS: all pre-genesis checks" || { echo "NOT READY: fix the FAIL lines"; exit 1; }

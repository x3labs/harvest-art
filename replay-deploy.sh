#!/bin/bash
#
# Deploys BidTicket, Harvest and Auctions to a new chain at the same addresses
# they have on Base, by replaying the Base deploy transactions at the same
# deployer nonces, then copying Base's contract settings.
#
#   nonce 0  BidTicket CREATE          -> 0x62613AA9594D0116b5CA23aCd37dDDAc90c67E5c
#   nonce 1  BidTicket.setHarvestContract(current Harvest)
#   nonce 2  BidTicket.setAuctionsContract(current Auctions)
#   nonce 3  BidTicket.setURI(1, ...)
#   nonce 4  factory.safeCreate2(Harvest)  -> 0x000000000000F10286D9c1c5d4635a25070572b6
#   nonce 5  factory.safeCreate2(Auctions) -> 0x00000000000016AF6F453a28C22C25cFC1b74Dd1
#   nonce 6+ settings setters, only where the new chain differs from Base
#
# BidTicket's address depends on the deployer's nonce, so the deployer's FIRST
# transaction on the new chain must be the BidTicket deploy. Funding the
# deployer is fine (receiving ETH does not use a nonce). Sending anything else
# from the deployer first loses the BidTicket address on that chain for good.
#
# Bytecode is replayed from the Base broadcasts, not recompiled: today's build
# differs and would give different CREATE2 addresses.
#
# Usage:
#   ./replay-deploy.sh fork <chain-id> <rpc-url>       # dry run on a local anvil fork
#   ./replay-deploy.sh broadcast <chain-id> <rpc-url>  # real deploy, prompts for the key
#
# BASE_RPC_URL (defaults to Alchemy with ALCHEMY_API_KEY) is read for settings.
#
# Optional overrides (Base's values are copied otherwise):
#   SERVICE_FEE=0.07        Harvest service fee in the chain's gas token (ether
#                           units). Set it on any chain whose gas token is not
#                           ETH: Base's 0.02 would mean 0.02 BNB/HYPE/MON.
#   MAX_TOKENS_PER_TX=40    Harvest batch cap. The website sizes batches from it.
#   HARVEST_ONLY=1          Skip the Auctions deploy (nonce 5) and its settings.
#                           Auctions is CREATE2, so it can still be deployed at
#                           the same address later.

set -euo pipefail
cd "$(dirname "$0")"
[ -f .env.local ] && source .env.local
export FOUNDRY_DISABLE_NIGHTLY_WARNING=1

DEPLOYER=0x69B1A9f37fFEe30a992388A46883c6880527B818
FACTORY=0x0000000000FFe8B47B3e2130213B802212439497
BID_TICKET=0x62613AA9594D0116b5CA23aCd37dDDAc90c67E5c
HARVEST=0x000000000000F10286D9c1c5d4635a25070572b6
AUCTIONS=0x00000000000016AF6F453a28C22C25cFC1b74Dd1
BASE_RPC_URL=${BASE_RPC_URL:-https://base-mainnet.g.alchemy.com/v2/${ALCHEMY_API_KEY:-}}
FORK_PORT=8549
HARVEST_ONLY=${HARVEST_ONLY:-}
MAX_TOKENS_PER_TX=${MAX_TOKENS_PER_TX:-}
SERVICE_FEE_WEI=""
if [ -n "${SERVICE_FEE:-}" ]; then
    SERVICE_FEE_WEI=$(cast to-wei "$SERVICE_FEE")
fi

usage() {
    sed -n 24,25p "$0"
    exit 1
}

[ $# -eq 3 ] || usage
mode=$1
chain_id=$2
target_rpc=$3
[[ $mode == fork || $mode == broadcast ]] || usage

# Input of the Base broadcast transaction with the given nonce.
base_input() {
    python3 -I - "$1" <<'EOF'
import json, sys
nonce = int(sys.argv[1])
for script in ["DeployBidTicket", "DeployHarvest", "DeployAuctions"]:
    run = json.load(open(f"broadcast/{script}.s.sol/8453/run-latest.json"))
    for tx in run["transactions"]:
        if int(tx["transaction"]["nonce"], 16) == nonce:
            print(tx["transaction"]["input"])
            sys.exit(0)
sys.exit(f"no Base deploy tx with nonce {nonce}")
EOF
}

has_code() {
    [ "$(cast code --rpc-url "$rpc" "$1")" != "0x" ]
}

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

# --- connect -----------------------------------------------------------------

anvil_pid=""
cleanup() { [ -n "$anvil_pid" ] && kill "$anvil_pid" 2>/dev/null || true; }
trap cleanup EXIT

if [ "$mode" = fork ]; then
    # ANVIL_ARGS: extra anvil flags, e.g. "--gas-limit 30000000" for HyperEVM big blocks.
    anvil --fork-url "$target_rpc" --port $FORK_PORT --silent ${ANVIL_ARGS:-} &
    anvil_pid=$!
    rpc=http://127.0.0.1:$FORK_PORT
    for _ in $(seq 1 60); do cast chain-id --rpc-url "$rpc" >/dev/null 2>&1 && break; sleep 0.5; done
    cast rpc --rpc-url "$rpc" anvil_impersonateAccount "$DEPLOYER" >/dev/null
    cast rpc --rpc-url "$rpc" anvil_setBalance "$DEPLOYER" 0x8AC7230489E80000 >/dev/null
    signer=(--unlocked --from "$DEPLOYER")
else
    rpc=$target_rpc
    # cast ignores ETH_PRIVATE_KEY, so the key goes on the command line.
    read -r -s -p "Deployer private key: " private_key
    echo
    private_key=$(echo -n "$private_key" | tr -d '[:space:]')
    [[ $private_key == 0x* ]] || private_key="0x$private_key"
    address=$(cast wallet address --private-key "$private_key" 2>/dev/null) ||
        fail "could not read that private key"
    [ "$address" = "$DEPLOYER" ] || fail "key is for $address, not the deployer $DEPLOYER"
    signer=(--private-key "$private_key")
fi

# --- preflight ---------------------------------------------------------------

[ "$(cast chain-id --rpc-url "$rpc")" = "$chain_id" ] || fail "RPC is not chain $chain_id"
has_code "$FACTORY" || fail "CREATE2 factory $FACTORY is not deployed on this chain"
nonce=$(cast nonce --rpc-url "$rpc" "$DEPLOYER")
[ "$nonce" = 0 ] || fail "deployer nonce is $nonce, must be 0 for BidTicket to land at $BID_TICKET"
for a in $BID_TICKET $HARVEST $AUCTIONS; do
    has_code "$a" && fail "$a already has code on this chain"
done
# HyperEVM small blocks cap gas at 3M and the Auctions deploy needs ~3.75M, so
# the deployer must be on big blocks (a HyperCore evmUserModify action, not an
# EVM tx, so it does not use a nonce).
if [ "$mode" = broadcast ] && [ "$chain_id" = 999 ] && [ -z "$HARVEST_ONLY" ]; then
    big=$(cast rpc --rpc-url "$rpc" eth_usingBigBlocks "$DEPLOYER")
    [ "$big" = true ] || fail "deployer is not on HyperEVM big blocks; enable them or set HARVEST_ONLY=1"
fi
[ "$(cast compute-address "$DEPLOYER" --nonce 0 | awk '{print $NF}')" = "$BID_TICKET" ] ||
    fail "deployer nonce 0 does not map to $BID_TICKET"

[ -n "$SERVICE_FEE_WEI" ] && echo "Service fee override: $SERVICE_FEE ($SERVICE_FEE_WEI wei)"
[ -n "$MAX_TOKENS_PER_TX" ] && echo "maxTokensPerTx override: $MAX_TOKENS_PER_TX"
[ -n "$HARVEST_ONLY" ] && echo "HARVEST_ONLY: Auctions will not be deployed"
echo "Chain $chain_id, deployer $DEPLOYER, balance $(cast balance --ether --rpc-url "$rpc" "$DEPLOYER") ETH"

if [ "$mode" = broadcast ]; then
    read -r -p "Broadcast the deploy to chain $chain_id? Type 'deploy' to continue: " answer
    [ "$answer" = deploy ] || fail "aborted"
fi

send() {
    local nonce=$1
    shift
    echo "-> nonce $nonce: $*" | cut -c1-140
    cast send --rpc-url "$rpc" "${signer[@]}" --nonce "$nonce" "$@" >/dev/null
}

# --- deploy ------------------------------------------------------------------

send 0 --create "$(base_input 0)"
has_code "$BID_TICKET" || fail "BidTicket did not land at $BID_TICKET"

# The Base broadcast pointed BidTicket at older Harvest/Auctions addresses that
# were changed later; use the current ones here.
send 1 "$BID_TICKET" "setHarvestContract(address)" "$HARVEST"
send 2 "$BID_TICKET" "setAuctionsContract(address)" "$AUCTIONS"
send 3 "$BID_TICKET" "$(base_input 3)"

send 4 "$FACTORY" "$(base_input 4)"
has_code "$HARVEST" || fail "Harvest did not land at $HARVEST"
next_nonce=5
if [ -z "$HARVEST_ONLY" ]; then
    send 5 "$FACTORY" "$(base_input 5)"
    has_code "$AUCTIONS" || fail "Auctions did not land at $AUCTIONS"
    next_nonce=6
fi

# --- settings ----------------------------------------------------------------

# contract getter setter type [value to use instead of Base's]
copy_setting() {
    local contract=$1 getter=$2 setter=$3 type=$4 override=${5:-}
    local want have
    if [ -n "$override" ]; then
        want=$override
    else
        want=$(cast call --rpc-url "$BASE_RPC_URL" "$contract" "$getter()($type)" | awk '{print $1}')
    fi
    have=$(cast call --rpc-url "$rpc" "$contract" "$getter()($type)" | awk '{print $1}')
    if [ "$want" != "$have" ]; then
        send $next_nonce "$contract" "$setter($type)" "$want"
        next_nonce=$((next_nonce + 1))
    fi
}

echo "Copying settings from Base"
copy_setting $HARVEST theBarn setBarn address
copy_setting $HARVEST theFarmer setFarmer address
copy_setting $HARVEST salePrice setSalePrice uint256
copy_setting $HARVEST serviceFee setServiceFee uint256 "$SERVICE_FEE_WEI"
copy_setting $HARVEST maxTokensPerTx setMaxTokensPerTx uint256 "$MAX_TOKENS_PER_TX"
copy_setting $HARVEST bidTicketTokenId setBidTicketTokenId uint256
copy_setting $HARVEST bidTicketMultiplier setBidTicketMultiplier uint256
if [ -z "$HARVEST_ONLY" ]; then
    copy_setting $AUCTIONS theBarn setBarnAddress address
    copy_setting $AUCTIONS theFarmer setFarmerAddress address
    copy_setting $AUCTIONS abandonmentFeePercent setAbandonmentFeePercent uint256
    copy_setting $AUCTIONS antiSnipeDuration setAntiSnipeDuration uint256
    copy_setting $AUCTIONS auctionDuration setAuctionDuration uint256
    copy_setting $AUCTIONS bidTicketCostBid setBidTicketCostBid uint256
    copy_setting $AUCTIONS bidTicketCostStart setBidTicketCostStart uint256
    copy_setting $AUCTIONS bidTicketTokenId setBidTicketTokenId uint256
    copy_setting $AUCTIONS maxTokens setMaxTokens uint256
    copy_setting $AUCTIONS minBidIncrement setMinBidIncrement uint256
    copy_setting $AUCTIONS minStartingBid setMinStartingBid uint256
    copy_setting $AUCTIONS outbidRewardPercent setOutbidRewardPercent uint256
    copy_setting $AUCTIONS settlementDuration setSettlementDuration uint256
fi

# --- verify ------------------------------------------------------------------

check() {
    local label=$1 got=$2 want=$3
    if [ "$got" = "$want" ]; then echo "ok   $label = $got"; else echo "FAIL $label = $got (want $want)"; failed=1; fi
}
failed=0
lc() { tr '[:upper:]' '[:lower:]'; }
deployed="$BID_TICKET $HARVEST"
[ -z "$HARVEST_ONLY" ] && deployed="$deployed $AUCTIONS"
for a in $deployed; do
    check "codehash $a" "$(cast keccak "$(cast code --rpc-url "$rpc" "$a")")" \
        "$(cast keccak "$(cast code --rpc-url "$BASE_RPC_URL" "$a")")"
done
pairs=("$BID_TICKET harvestContract" "$BID_TICKET auctionsContract" "$BID_TICKET owner"
       "$HARVEST bidTicket" "$HARVEST owner")
[ -z "$HARVEST_ONLY" ] && pairs+=("$AUCTIONS bidTicket" "$AUCTIONS owner")
for c in "${pairs[@]}"; do
    set -- $c
    check "$2 of $1" "$(cast call --rpc-url "$rpc" "$1" "$2()(address)" | lc)" \
        "$(cast call --rpc-url "$BASE_RPC_URL" "$1" "$2()(address)" | lc)"
done
check "BidTicket uri(1)" "$(cast call --rpc-url "$rpc" $BID_TICKET "uri(uint256)(string)" 1)" \
    "$(cast call --rpc-url "$BASE_RPC_URL" $BID_TICKET "uri(uint256)(string)" 1)"

echo "Deployer nonce now $(cast nonce --rpc-url "$rpc" "$DEPLOYER"), balance $(cast balance --ether --rpc-url "$rpc" "$DEPLOYER") ETH"
[ $failed = 0 ] || fail "verification failed"
echo "Done ($mode)."

#!/bin/bash

source .env.local

if [ -z "$ALCHEMY_API_KEY" ]; then
    echo "Missing ALCHEMY_API_KEY"
    exit 1
fi

anvil() {
    local script_name=$1
    local is_testnet=true
    local script=$(get_script $script_name $is_testnet)

    if [ -z "$script" ]; then
        echo "Unsupported script: $script_name"
        exit 1
    fi

    forge script $script \
        -vvvv \
        --fork-url http://localhost:8545 \
        --optimize \
        --optimizer-runs 10000 \
        --gas-estimate-multiplier 200 \
        --sender $ADDRESS_DEPLOYER \
        --interactives 1 \
        --broadcast
}

get_rpc_url() {
    local network=$1
    
    case $network in
        sepolia)
            echo -n "https://eth-sepolia.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        holesky)
            echo -n "https://eth-holesky.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        base-sepolia)
            echo -n "https://base-sepolia.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        amoy)
            echo -n "https://polygon-amoy.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        mainnet)
            echo -n "https://eth-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        polygon)
            echo -n "https://polygon-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        optimism)
            echo -n "https://opt-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        arbitrum)
            echo -n "https://arb-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        base)
            echo -n "https://base-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        zksync)
            echo -n "https://zksync-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        zksync-sepolia)
            echo -n "https://zksync-sepolia.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        blast)
            echo -n "https://blast-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        avalanche)
            echo -n "https://avax-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        apechain)
            echo -n "https://apechain-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        abstract)
            echo -n "https://abstract-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        zora)
            echo -n "https://zora-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        robinhood)
            echo -n "https://robinhood-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        bnb)
            echo -n "https://bnb-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        monad)
            echo -n "https://monad-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        hyperevm)
            echo -n "https://hyperliquid-mainnet.g.alchemy.com/v2/$ALCHEMY_API_KEY"
            ;;
        *)
            echo -n ""
            ;;
    esac
}

# Live chains, for "all". Prices for each are in script/Prices.sol.
ALL_NETWORKS="mainnet polygon arbitrum optimism base avalanche apechain robinhood bnb monad hyperevm"

get_script() {
    local script_name=$1
    local is_testnet=$2

    case $script_name in
        all)
            if [ "$is_testnet" = true ]; then
                echo -n "script/DeployAllTestnet.s.sol:DeployAll"
            else
                echo -n "script/DeployAll.s.sol:DeployAll"
            fi
            ;;
        harvest)
            echo -n "script/DeployHarvest.s.sol:Deploy"
            ;;
        auctions)
            if [ "$is_testnet" = true ]; then
                echo -n "script/DeployAuctionsTestnet.s.sol:DeployTestnet"
            else
                echo -n "script/DeployAuctions.s.sol:Deploy"
            fi
            ;;
        bidticket)
            if [ "$is_testnet" = true ]; then
                echo -n "script/DeployBidTicketTestnet.s.sol:DeployTestnet"
            else
                echo -n "script/DeployBidTicket.s.sol:Deploy"
            fi
            ;;
        dispenser)
            echo -n "script/DeployTicketDispenser.s.sol:Deploy"
            ;;
        mocks)
            echo -n "script/DeployMockTokens.s.sol:DeployMockTokens"
            ;;
        newdrop)
            echo -n "script/NewDrop.s.sol:NewDrop"
            ;;
        settings)
            echo -n "script/UpdateSettings.s.sol:UpdateSettings"
            ;;
        prices)
            echo -n "script/UpdatePrices.s.sol:UpdatePrices"
            ;;
        *)
            echo -n ""
            ;;
    esac
}

run_script() {
    local network=$1
    local script_name=$2

    local rpc_url=$(get_rpc_url $network)

    if [ -z "$rpc_url" ]; then
        echo "Unsupported network: $network"
        exit 1
    fi

    local is_testnet=false

    if [[ $network == "sepolia" || $network == "amoy" || $network == "mumbai" || $network == "holesky" || $network == "base-sepolia" ]]; then
        is_testnet=true
    fi

    local script=$(get_script $script_name $is_testnet)

    if [ -z "$script" ]; then
        echo "Unsupported script: $script_name"
        exit 1
    fi

    if [ -z "$ADDRESS_DEPLOYER" ]; then
        echo "Missing ADDRESS_DEPLOYER"
        exit 1
    fi

    # signer: "dry-run" simulates only; a private key broadcasts with it;
    # empty broadcasts after prompting for the key (--interactives).
    local signer=${3:-}
    local auth=(--interactives 1 --broadcast)
    if [ "$signer" = dry-run ]; then
        auth=()
    elif [ -n "$signer" ]; then
        auth=(--private-key "$signer" --broadcast)
    fi

    # EIP-1559 by default: a legacy tx has one fixed gas price, which fails
    # with "max fee per gas less than block base fee" when the base fee ticks
    # up between estimate and send (seen on Arbitrum and Robinhood).
    # LEGACY=1 brings back --legacy for a chain that needs it.
    local tx_type=()
    [ -n "${LEGACY:-}" ] && tx_type=(--legacy)

    # Forge estimates gas with Ethereum's costs. Monad charges more for cold
    # state access (a setter needs ~41k there vs ~29k on Base), so 125% runs
    # out of gas, and Monad bills the whole gas limit even then.
    local gas_multiplier=125
    [ "$network" = monad ] && gas_multiplier=200

    forge script $script \
        -vvv \
        --rpc-url "$rpc_url" \
        --optimize \
        --optimizer-runs 100000 \
        --gas-estimate-multiplier $gas_multiplier \
        --retries 100 \
        --sender "$ADDRESS_DEPLOYER" \
        "${tx_type[@]}" \
        "${auth[@]}"
}

# Runs a script on every network in ALL_NETWORKS: a dry run on each first,
# then one confirmation and one key prompt to broadcast them all.
run_all() {
    local script_name=$1

    if [ "$script_name" != prices ]; then
        echo "\"all\" only supports the prices script"
        exit 1
    fi

    local failed=()
    for network in $ALL_NETWORKS; do
        echo "=== $network (dry run)"
        run_script $network $script_name dry-run 2>&1 |
            grep -E "Chain [0-9]+|^  |Error|revert" || failed+=("$network")
    done
    if [ ${#failed[@]} -gt 0 ]; then
        echo "Dry run printed nothing for: ${failed[*]} (check the RPC or rerun one network alone)"
    fi

    read -r -p "Broadcast these changes on all networks? Type 'yes' to continue: " answer
    [ "$answer" = yes ] || { echo "Aborted"; exit 1; }

    read -r -s -p "Deployer private key: " private_key
    echo
    private_key=$(echo -n "$private_key" | tr -d '[:space:]')
    [[ $private_key == 0x* ]] || private_key="0x$private_key"
    if [ "$(cast wallet address --private-key "$private_key" 2>/dev/null)" != "$ADDRESS_DEPLOYER" ]; then
        echo "That key is not for ADDRESS_DEPLOYER ($ADDRESS_DEPLOYER)"
        exit 1
    fi

    for network in $ALL_NETWORKS; do
        echo "=== $network"
        run_script $network $script_name "$private_key" ||
            echo "!!! $network failed; rerun it with: $0 $network $script_name"
    done
}

if [ $# -ne 2 ]; then
    echo "Usage: $0 <network> <script_name>"
    echo "       DRY_RUN=1 $0 <network> <script_name>   # simulate, send nothing"
    echo "       $0 all prices                          # every live chain"
    echo "Networks: anvil, sepolia, mainnet, polygon, optimism, arbitrum, base, base-sepolia, zksync,"
    echo "          avalanche, apechain, robinhood, bnb, monad, hyperevm"
    echo "Script names: all, harvest, auctions, bidticket, dispenser, mocks, newdrop, settings, prices"
    exit 1
fi

network=$1
script_name=$2

case $network in
    anvil)
        anvil $script_name
        ;;
    all)
        run_all $script_name
        ;;
    *)
        run_script $network $script_name ${DRY_RUN:+dry-run}
        ;;
esac

exit 0
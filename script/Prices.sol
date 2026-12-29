// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

/// Target prices per chain, in each chain's native token (`ether` = 1 whole
/// token: 1 ETH, 1 POL, 1 BNB, ...). Edit here, then run
/// `./forge-script.sh all prices` to dry-run every chain and broadcast.
///
/// serviceFee is the Harvest fee per batch (target about $50).
/// minStartingBid and minBidIncrement are Auctions settings; they are skipped
/// on chains without Auctions (HyperEVM until it is deployed there).
library Prices {
    struct Price {
        string symbol;
        uint256 serviceFee;
        uint256 minStartingBid;
        uint256 minBidIncrement;
    }

    function forChain(uint256 chainId) internal pure returns (Price memory) {
        // ETH chains: Ethereum, Optimism, Base, Arbitrum, Robinhood
        if (chainId == 1 || chainId == 10 || chainId == 8453 || chainId == 42161 || chainId == 4663) {
            return Price("ETH", 0.03 ether, 0.03 ether, 0.01 ether);
        }
        if (chainId == 137) return Price("POL", 500 ether, 50 ether, 10 ether); // Polygon
        if (chainId == 43114) return Price("AVAX", 10 ether, 3 ether, 0.01 ether); // Avalanche
        if (chainId == 33139) return Price("APE", 500 ether, 100 ether, 0.01 ether); // ApeChain
        if (chainId == 56) return Price("BNB", 0.1 ether, 0.1 ether, 0.03 ether); // BNB Chain
        if (chainId == 143) return Price("MON", 5000 ether, 5000 ether, 2000 ether); // Monad
        if (chainId == 999) return Price("HYPE", 1 ether, 1 ether, 0.2 ether); // HyperEVM

        revert(string.concat("No prices for chain ", _toString(chainId)));
    }

    function _toString(uint256 value) private pure returns (string memory) {
        if (value == 0) return "0";
        uint256 digits;
        for (uint256 v = value; v != 0; v /= 10) digits++;
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            buffer[--digits] = bytes1(uint8(48 + (value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}

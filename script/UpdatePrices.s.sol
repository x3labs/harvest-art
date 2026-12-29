// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import "forge-std/console.sol";
import "forge-std/Script.sol";
import "../src/Auctions.sol";
import "../src/Harvest.sol";
import "./Prices.sol";

/// Sets Harvest and Auctions prices on the current chain to the values in
/// Prices.sol. Only values that differ are sent, so re-running is a no-op.
///
///   ./forge-script.sh <network> prices   # one chain
///   ./forge-script.sh all prices         # every chain, dry run first
contract UpdatePrices is Script {
    // Same addresses on every chain (CREATE2).
    address constant HARVEST = 0x000000000000F10286D9c1c5d4635a25070572b6;
    address constant AUCTIONS = 0x00000000000016AF6F453a28C22C25cFC1b74Dd1;

    function run() external {
        Prices.Price memory p = Prices.forChain(block.chainid);
        Harvest harvest = Harvest(payable(HARVEST));
        Auctions auctions = Auctions(AUCTIONS);
        bool hasAuctions = AUCTIONS.code.length > 0;

        require(HARVEST.code.length > 0, "Harvest is not deployed on this chain");
        require(harvest.owner() == msg.sender, "sender is not the Harvest owner");

        console.log("Chain %s (%s)", block.chainid, p.symbol);

        bool changeFee = harvest.serviceFee() != p.serviceFee;
        bool changeStart = hasAuctions && auctions.minStartingBid() != p.minStartingBid;
        bool changeIncrement = hasAuctions && auctions.minBidIncrement() != p.minBidIncrement;

        _report("Harvest.serviceFee", harvest.serviceFee(), p.serviceFee, p.symbol);
        if (hasAuctions) {
            _report("Auctions.minStartingBid", auctions.minStartingBid(), p.minStartingBid, p.symbol);
            _report("Auctions.minBidIncrement", auctions.minBidIncrement(), p.minBidIncrement, p.symbol);
        } else {
            console.log("  Auctions not deployed: skipping bid settings");
        }

        if (!changeFee && !changeStart && !changeIncrement) {
            console.log("  Nothing to change");
            return;
        }

        vm.startBroadcast();
        if (changeFee) harvest.setServiceFee(p.serviceFee);
        if (changeStart) auctions.setMinStartingBid(p.minStartingBid);
        if (changeIncrement) auctions.setMinBidIncrement(p.minBidIncrement);
        vm.stopBroadcast();

        require(harvest.serviceFee() == p.serviceFee, "serviceFee not updated");
        if (hasAuctions) {
            require(auctions.minStartingBid() == p.minStartingBid, "minStartingBid not updated");
            require(auctions.minBidIncrement() == p.minBidIncrement, "minBidIncrement not updated");
        }
    }

    function _report(string memory label, uint256 current, uint256 target, string memory symbol) private pure {
        string memory line = string.concat("  ", label, ": ", _amount(current, symbol));
        if (current == target) {
            console.log(string.concat(line, " (unchanged)"));
        } else {
            console.log(string.concat(line, " -> ", _amount(target, symbol)));
        }
    }

    /// 18-decimal amount as "1.25 SYM", trailing zeros trimmed.
    function _amount(uint256 wei_, string memory symbol) private pure returns (string memory) {
        string memory whole = vm.toString(wei_ / 1e18);
        uint256 frac = wei_ % 1e18;
        if (frac == 0) return string.concat(whole, " ", symbol);
        bytes memory digits = bytes(vm.toString(frac + 1e18)); // "1" + 18 digits
        uint256 end = digits.length;
        while (digits[end - 1] == "0") end--;
        bytes memory fraction = new bytes(end - 1);
        for (uint256 i = 1; i < end; i++) fraction[i - 1] = digits[i];
        return string.concat(whole, ".", string(fraction), " ", symbol);
    }
}

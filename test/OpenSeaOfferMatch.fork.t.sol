// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import "forge-std/Test.sol";

interface IERC721Match {
    function ownerOf(uint256 tokenId) external view returns (address);
    function setApprovalForAll(address operator, bool approved) external;
}

interface IERC20Match {
    function balanceOf(address account) external view returns (uint256);
}

/**
 * Replays a real OpenSea offer through Seaport.matchAdvancedOrders exactly as
 * the website builds it: the bid (with OpenSea's signed-zone extraData, bound
 * to the token owner) matched against the owner's mirror order whose
 * consideration splits the net WETH between the owner and the fee recipient.
 *
 * The fixture is produced by harvest.art.website/scripts/fetch-offer-fixture.ts
 * and expires within minutes, so capture and run back to back:
 *
 *   MAINNET_RPC_URL=https://ethereum-rpc.publicnode.com forge test --match-contract OpenSeaOfferMatchForkTest -vv
 *
 * Skipped when MAINNET_RPC_URL or the fixture is missing.
 */
contract OpenSeaOfferMatchForkTest is Test {
    address constant SEAPORT_1_6 = 0x0000000000000068F116a894984e2DB1123eB395;
    address constant OPENSEA_CONDUIT = 0x1E0049783F008A0085193E00003D00cd54003c71;
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    string constant FIXTURE_PATH = "test/fixtures/opensea-offer.json";

    function test_fork_live_openSeaOfferMatch() public {
        string memory rpcUrl = vm.envOr("MAINNET_RPC_URL", string(""));
        vm.skip(bytes(rpcUrl).length == 0);

        string memory json;
        try vm.readFile(FIXTURE_PATH) returns (string memory contents) {
            json = contents;
        } catch {
            vm.skip(true);
            return;
        }
        vm.skip(vm.parseJsonUint(json, ".chainId") != 1);

        vm.createSelectFork(rpcUrl, vm.parseJsonUint(json, ".blockNumber"));

        address owner_ = vm.parseJsonAddress(json, ".owner");
        address feeRecipient = vm.parseJsonAddress(json, ".feeRecipient");
        address nft = vm.parseJsonAddress(json, ".nftContract");
        uint256 tokenId = vm.parseJsonUint(json, ".tokenId");
        uint256 expectedUser = vm.parseJsonUint(json, ".expectedUserPayoutWei");
        uint256 expectedFee = vm.parseJsonUint(json, ".expectedFeeWei");
        bytes memory callData = vm.parseJsonBytes(json, ".calldata");

        assertEq(IERC721Match(nft).ownerOf(tokenId), owner_, "fixture owner no longer holds the token");

        // What the website asks the seller to approve before selling.
        vm.prank(owner_);
        IERC721Match(nft).setApprovalForAll(OPENSEA_CONDUIT, true);

        uint256 ownerBefore = IERC20Match(WETH).balanceOf(owner_);
        uint256 feeBefore = IERC20Match(WETH).balanceOf(feeRecipient);

        vm.prank(owner_);
        (bool ok, bytes memory ret) = SEAPORT_1_6.call(callData);
        if (!ok) console.logBytes(ret);
        assertTrue(ok, "matchAdvancedOrders reverted");

        assertTrue(IERC721Match(nft).ownerOf(tokenId) != owner_, "token did not leave the seller");
        assertEq(IERC20Match(WETH).balanceOf(owner_) - ownerBefore, expectedUser, "seller WETH");
        assertEq(IERC20Match(WETH).balanceOf(feeRecipient) - feeBefore, expectedFee, "fee recipient WETH");

        console.log("Live match OK: token %s #%s", nft, tokenId);
        console.log("Seller received %s wei, fee recipient %s wei", expectedUser, expectedFee);
    }
}

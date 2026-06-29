// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import "forge-std/Test.sol";
import "../src/NFTMarketplace.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

contract MockNFT is ERC721 {
    uint256 public nextId;

    constructor() ERC721("MockNFT", "MNFT") {}

    function mint(address to) external returns (uint256 tokenId) {
        tokenId = nextId++;
        _mint(to, tokenId);
    }
}

contract NFTMarketplaceTest is Test {
    NFTMarketplace public market;
    MockNFT public nft;

    address public owner = address(this);
    address public alice = address(0xA11CE);
    address public bob = address(0xB0B);

    uint256 public aliceTokenId;
    uint256 public bobTokenId;

    receive() external payable {}

    function setUp() public {
        market = new NFTMarketplace(2);
        nft = new MockNFT();
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.prank(alice);
        aliceTokenId = nft.mint(alice);
        vm.prank(bob);
        bobTokenId = nft.mint(bob);
    }

    function testList() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();
        bytes32 key = keccak256(abi.encodePacked(address(nft), aliceTokenId));
        (address seller,,, uint256 price, bool active) = market.listings(key);
        assertEq(seller, alice);
        assertEq(price, 1 ether);
        assertEq(active, true);
    }

    function testBuy() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        uint256 aliceBalanceBefore = alice.balance;
        vm.prank(bob);
        market.buy{value: 1 ether}(address(nft), aliceTokenId);

        assertEq(nft.ownerOf(aliceTokenId), bob);
        assertEq(market.accumulatedFees(), 0.02 ether);
        assertEq(alice.balance, aliceBalanceBefore + 0.98 ether);
    }

    function testBuyIncorrectPaymentReverts() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        vm.prank(bob);
        vm.expectRevert(NFTMarketplace.IncorrectPayment.selector);
        market.buy{value: 0.5 ether}(address(nft), aliceTokenId);
    }

    function testDelist() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        market.delist(address(nft), aliceTokenId);
        vm.stopPrank();

        assertEq(nft.ownerOf(aliceTokenId), alice);
        bytes32 key = keccak256(abi.encodePacked(address(nft), aliceTokenId));
        (,,,, bool active) = market.listings(key);
        assertFalse(active);
    }

    function testDelistNotSellerReverts() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        vm.prank(bob);
        vm.expectRevert(NFTMarketplace.NotSeller.selector);
        market.delist(address(nft), aliceTokenId);
    }

    function testMakeOffer() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        vm.prank(bob);
        market.makeOffer{value: 0.8 ether}(address(nft), aliceTokenId, 1 days);

        bytes32 key = keccak256(abi.encodePacked(address(nft), aliceTokenId));
        (address buyer, uint256 amount,, bool active) = market.offers(key);
        assertEq(buyer, bob);
        assertEq(amount, 0.8 ether);
        assertEq(active, true);
    }

    function testAcceptOffer() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        vm.prank(bob);
        market.makeOffer{value: 0.8 ether}(address(nft), aliceTokenId, 1 days);

        uint256 aliceBalanceBefore = alice.balance;
        vm.prank(alice);
        market.acceptOffer(address(nft), aliceTokenId);

        assertEq(nft.ownerOf(aliceTokenId), bob);
        assertEq(market.accumulatedFees(), 0.016 ether);
        assertEq(alice.balance, aliceBalanceBefore + 0.784 ether);
    }

    function testCancelOffer() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        uint256 bobBalanceBefore = bob.balance;
        vm.prank(bob);
        market.makeOffer{value: 0.8 ether}(address(nft), aliceTokenId, 1 days);

        vm.prank(bob);
        market.cancelOffer(address(nft), aliceTokenId);

        assertEq(bob.balance, bobBalanceBefore);
    }

    function testWithdrawFees() public {
        vm.startPrank(alice);
        nft.approve(address(market), aliceTokenId);
        market.list(address(nft), aliceTokenId, 1 ether);
        vm.stopPrank();

        vm.prank(bob);
        market.buy{value: 1 ether}(address(nft), aliceTokenId);

        uint256 ownerBalanceBefore = owner.balance;
        market.withdrawFees();
        assertEq(owner.balance, ownerBalanceBefore + 0.02 ether);
        assertEq(market.accumulatedFees(), 0);
    }

    function testWithdrawFeesNoFeesReverts() public {
        vm.expectRevert(NFTMarketplace.NoFees.selector);
        market.withdrawFees();
    }
}

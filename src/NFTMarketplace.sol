// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title NFTMarketplace
/// @notice Buy, sell and make offers on ERC-721 NFTs on Arc Testnet.
/// @dev Native USDC (18 decimals) is used for all payments.
contract NFTMarketplace is IERC721Receiver, ReentrancyGuard {
    address public owner;
    uint256 public feePercent;
    uint256 public accumulatedFees;

    struct Listing {
        address seller;
        address nftContract;
        uint256 tokenId;
        uint256 price;
        bool active;
    }

    struct Offer {
        address buyer;
        uint256 amount;
        uint256 expiry;
        bool active;
    }

    mapping(bytes32 => Listing) public listings;
    mapping(bytes32 => Offer) public offers;
    bytes32[] public listingKeys;

    event Listed(bytes32 indexed key, address indexed seller, address nftContract, uint256 tokenId, uint256 price);
    event Sold(bytes32 indexed key, address indexed buyer, address indexed seller, uint256 price);
    event Delisted(bytes32 indexed key, address indexed seller);
    event OfferMade(bytes32 indexed key, address indexed buyer, uint256 amount, uint256 expiry);
    event OfferAccepted(bytes32 indexed key, address indexed seller, address indexed buyer, uint256 amount);
    event OfferCancelled(bytes32 indexed key, address indexed buyer);
    event FeesWithdrawn(address indexed owner, uint256 amount);

    error NotOwner();
    error NotSeller();
    error ListingNotActive();
    error OfferNotActive();
    error OfferExpired();
    error IncorrectPayment();
    error InvalidPrice();
    error InvalidFee();
    error NoFees();
    error InvalidExpiry();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(uint256 _feePercent) {
        require(_feePercent <= 10, "Max fee is 10%");
        owner = msg.sender;
        feePercent = _feePercent;
    }

    function _listingKey(address nftContract, uint256 tokenId) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(nftContract, tokenId));
    }

    /// @notice List an NFT for sale. Caller must approve this contract first.
    function list(address nftContract, uint256 tokenId, uint256 price) external nonReentrant {
        if (price == 0) revert InvalidPrice();
        bytes32 key = _listingKey(nftContract, tokenId);
        IERC721(nftContract).transferFrom(msg.sender, address(this), tokenId);
        listings[key] = Listing(msg.sender, nftContract, tokenId, price, true);
        listingKeys.push(key);
        emit Listed(key, msg.sender, nftContract, tokenId, price);
    }

    /// @notice Buy a listed NFT at the asking price.
    function buy(address nftContract, uint256 tokenId) external payable nonReentrant {
        bytes32 key = _listingKey(nftContract, tokenId);
        Listing storage listing = listings[key];
        if (!listing.active) revert ListingNotActive();
        if (msg.value != listing.price) revert IncorrectPayment();
        listing.active = false;
        uint256 fee = (msg.value * feePercent) / 100;
        uint256 sellerProceeds = msg.value - fee;
        accumulatedFees += fee;
        IERC721(nftContract).transferFrom(address(this), msg.sender, tokenId);
        (bool ok,) = listing.seller.call{value: sellerProceeds}("");
        require(ok, "Payment failed");
        emit Sold(key, msg.sender, listing.seller, msg.value);
    }

    /// @notice Seller cancels a listing and reclaims the NFT.
    function delist(address nftContract, uint256 tokenId) external nonReentrant {
        bytes32 key = _listingKey(nftContract, tokenId);
        Listing storage listing = listings[key];
        if (!listing.active) revert ListingNotActive();
        if (listing.seller != msg.sender) revert NotSeller();
        listing.active = false;
        IERC721(nftContract).transferFrom(address(this), msg.sender, tokenId);
        emit Delisted(key, msg.sender);
    }

    /// @notice Make an offer on any listed NFT.
    function makeOffer(address nftContract, uint256 tokenId, uint256 expirySeconds) external payable nonReentrant {
        if (msg.value == 0) revert InvalidPrice();
        if (expirySeconds == 0) revert InvalidExpiry();
        bytes32 key = _listingKey(nftContract, tokenId);
        if (!listings[key].active) revert ListingNotActive();
        offers[key] = Offer(msg.sender, msg.value, block.timestamp + expirySeconds, true);
        emit OfferMade(key, msg.sender, msg.value, block.timestamp + expirySeconds);
    }

    /// @notice Seller accepts the outstanding offer.
    function acceptOffer(address nftContract, uint256 tokenId) external nonReentrant {
        bytes32 key = _listingKey(nftContract, tokenId);
        Listing storage listing = listings[key];
        if (!listing.active) revert ListingNotActive();
        if (listing.seller != msg.sender) revert NotSeller();
        Offer storage offer = offers[key];
        if (!offer.active) revert OfferNotActive();
        if (block.timestamp > offer.expiry) revert OfferExpired();
        listing.active = false;
        offer.active = false;
        uint256 fee = (offer.amount * feePercent) / 100;
        uint256 sellerProceeds = offer.amount - fee;
        accumulatedFees += fee;
        IERC721(nftContract).transferFrom(address(this), offer.buyer, tokenId);
        (bool ok,) = msg.sender.call{value: sellerProceeds}("");
        require(ok, "Payment failed");
        emit OfferAccepted(key, msg.sender, offer.buyer, offer.amount);
    }

    /// @notice Buyer cancels their offer and reclaims funds.
    function cancelOffer(address nftContract, uint256 tokenId) external nonReentrant {
        bytes32 key = _listingKey(nftContract, tokenId);
        Offer storage offer = offers[key];
        if (!offer.active) revert OfferNotActive();
        if (offer.buyer != msg.sender) revert NotOwner();
        offer.active = false;
        (bool ok,) = msg.sender.call{value: offer.amount}("");
        require(ok, "Refund failed");
        emit OfferCancelled(key, msg.sender);
    }

    /// @notice Owner withdraws accumulated marketplace fees.
    function withdrawFees() external onlyOwner nonReentrant {
        if (accumulatedFees == 0) revert NoFees();
        uint256 amount = accumulatedFees;
        accumulatedFees = 0;
        (bool ok,) = owner.call{value: amount}("");
        require(ok, "Withdraw failed");
        emit FeesWithdrawn(owner, amount);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external pure override returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {MarketplaceFees} from "./MarketplaceFees.sol";

/**
 * @title NFTMarketplace
 * @author NFT Marketplace Protocol
 * @notice Core marketplace for fixed-price listings of ERC-721 NFTs.
 * @dev Supports any ERC-721. Integrates platform fees and ERC-2981 royalties when available.
 *      Royalty calculation is performed by the marketplace; it does not assume protocol-level
 *      enforcement on external collections that do not implement ERC-2981.
 */
contract NFTMarketplace is MarketplaceFees {
    /// @notice Listing status.
    enum ListingStatus {
        None,
        Active,
        Sold,
        Cancelled
    }

    /// @notice Fixed-price listing data.
    struct Listing {
        address seller;
        address nftContract;
        uint256 tokenId;
        uint256 price;
        ListingStatus status;
    }

    /// @notice Mapping from listing ID to Listing.
    mapping(uint256 => Listing) public listings;

    /// @notice Mapping from (nftContract => tokenId) to active listing ID (0 if none).
    mapping(address => mapping(uint256 => uint256)) public activeListingId;

    /// @notice Next listing ID (starts at 1).
    uint256 public nextListingId = 1;

    /// @notice Emitted when an NFT is listed.
    event Listed(
        uint256 indexed listingId,
        address indexed seller,
        address indexed nftContract,
        uint256 tokenId,
        uint256 price
    );

    /// @notice Emitted when a listing price is updated.
    event ListingPriceUpdated(uint256 indexed listingId, uint256 oldPrice, uint256 newPrice);

    /// @notice Emitted when a listing is cancelled.
    event ListingCancelled(uint256 indexed listingId);

    /// @notice Emitted when an NFT is purchased.
    event Purchased(
        uint256 indexed listingId,
        address indexed buyer,
        address indexed seller,
        address nftContract,
        uint256 tokenId,
        uint256 price,
        uint256 platformFee,
        uint256 royaltyAmount
    );

    /// @notice Custom errors.
    error NotTokenOwner();
    error NotApprovedForMarketplace();
    error ListingNotActive();
    error NotListingSeller();
    error CannotBuyOwnNFT();
    error InsufficientPayment();
    error InvalidPrice();
    error TokenAlreadyListed();
    error ZeroAddress();
    error InvalidListingId();

    /**
     * @notice Deploys the marketplace.
     * @param initialOwner Admin/owner.
     * @param initialFeeBps Initial platform fee in basis points.
     * @param initialFeeRecipient Fee recipient.
     */
    constructor(
        address initialOwner,
        uint96 initialFeeBps,
        address initialFeeRecipient
    ) MarketplaceFees(initialOwner, initialFeeBps, initialFeeRecipient) {}

    /**
     * @notice Lists an NFT for sale at a fixed price.
     * @dev Caller must own the NFT and have approved this marketplace (or setApprovalForAll).
     * @param nftContract Address of the ERC-721 contract.
     * @param tokenId Token ID to list.
     * @param price Sale price in wei (must be > 0).
     * @return listingId The newly created listing ID.
     */
    function list(
        address nftContract,
        uint256 tokenId,
        uint256 price
    ) external nonReentrant whenNotPaused returns (uint256 listingId) {
        if (nftContract == address(0)) revert ZeroAddress();
        if (price == 0) revert InvalidPrice();

        IERC721 nft = IERC721(nftContract);
        if (nft.ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (!nft.isApprovedForAll(msg.sender, address(this)) && nft.getApproved(tokenId) != address(this)) {
            revert NotApprovedForMarketplace();
        }
        if (activeListingId[nftContract][tokenId] != 0) revert TokenAlreadyListed();

        listingId = nextListingId++;
        listings[listingId] = Listing({
            seller: msg.sender,
            nftContract: nftContract,
            tokenId: tokenId,
            price: price,
            status: ListingStatus.Active
        });
        activeListingId[nftContract][tokenId] = listingId;

        emit Listed(listingId, msg.sender, nftContract, tokenId, price);
    }

    /**
     * @notice Updates the price of an active listing.
     * @param listingId The listing to update.
     * @param newPrice New price in wei (must be > 0).
     */
    function updateListingPrice(uint256 listingId, uint256 newPrice) external nonReentrant whenNotPaused {
        Listing storage listing = listings[listingId];
        if (listing.status != ListingStatus.Active) revert ListingNotActive();
        if (listing.seller != msg.sender) revert NotListingSeller();
        if (newPrice == 0) revert InvalidPrice();

        uint256 oldPrice = listing.price;
        listing.price = newPrice;

        emit ListingPriceUpdated(listingId, oldPrice, newPrice);
    }

    /**
     * @notice Cancels an active listing. Only the seller may cancel.
     * @param listingId The listing to cancel.
     */
    function cancelListing(uint256 listingId) external nonReentrant whenNotPaused {
        Listing storage listing = listings[listingId];
        if (listing.status != ListingStatus.Active) revert ListingNotActive();
        if (listing.seller != msg.sender) revert NotListingSeller();

        listing.status = ListingStatus.Cancelled;
        activeListingId[listing.nftContract][listing.tokenId] = 0;

        emit ListingCancelled(listingId);
    }

    /**
     * @notice Purchases a listed NFT by paying the exact price in ETH.
     * @dev Handles platform fee, optional ERC-2981 royalty, and remaining proceeds to seller.
     *      Uses Checks-Effects-Interactions and nonReentrant.
     * @param listingId The listing to purchase.
     */
    function buy(uint256 listingId) external payable nonReentrant whenNotPaused {
        Listing storage listing = listings[listingId];
        if (listing.status != ListingStatus.Active) revert ListingNotActive();
        if (listing.seller == msg.sender) revert CannotBuyOwnNFT();
        if (msg.value < listing.price) revert InsufficientPayment();

        // Effects
        listing.status = ListingStatus.Sold;
        activeListingId[listing.nftContract][listing.tokenId] = 0;

        address seller = listing.seller;
        address nftContract = listing.nftContract;
        uint256 tokenId = listing.tokenId;
        uint256 price = listing.price;

        // Calculate fees and royalties
        uint256 platformFee = _calculatePlatformFee(price);
        uint256 royaltyAmount = 0;
        address royaltyReceiver = address(0);

        // Attempt ERC-2981 royalty lookup (safe for non-compliant contracts)
        if (IERC165(nftContract).supportsInterface(type(IERC2981).interfaceId)) {
            (royaltyReceiver, royaltyAmount) = IERC2981(nftContract).royaltyInfo(tokenId, price);
            // Cap royalty so seller + fee + royalty never exceeds price
            if (royaltyAmount + platformFee > price) {
                royaltyAmount = price > platformFee ? price - platformFee : 0;
            }
        }

        uint256 sellerProceeds = price - platformFee - royaltyAmount;

        // Interactions: transfer NFT first
        IERC721(nftContract).safeTransferFrom(seller, msg.sender, tokenId);

        // Pay royalty if any
        if (royaltyAmount > 0 && royaltyReceiver != address(0)) {
            _safeTransferETH(royaltyReceiver, royaltyAmount);
        }

        // Record and keep platform fee
        _recordFee(platformFee);

        // Pay seller
        if (sellerProceeds > 0) {
            _safeTransferETH(seller, sellerProceeds);
        }

        // Refund excess payment
        if (msg.value > price) {
            _safeTransferETH(msg.sender, msg.value - price);
        }

        emit Purchased(
            listingId,
            msg.sender,
            seller,
            nftContract,
            tokenId,
            price,
            platformFee,
            royaltyAmount
        );
    }

    /**
     * @notice Returns listing details.
     * @param listingId The listing ID.
     */
    function getListing(uint256 listingId) external view returns (Listing memory) {
        if (listingId == 0 || listingId >= nextListingId) revert InvalidListingId();
        return listings[listingId];
    }

    /**
     * @notice Checks whether a token currently has an active listing.
     */
    function isListed(address nftContract, uint256 tokenId) external view returns (bool) {
        uint256 id = activeListingId[nftContract][tokenId];
        return id != 0 && listings[id].status == ListingStatus.Active;
    }
}

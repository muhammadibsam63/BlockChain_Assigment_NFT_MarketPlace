// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {MarketplaceFees} from "./MarketplaceFees.sol";

/**
 * @title NFTAuction
 * @author NFT Marketplace Protocol
 * @notice English-style auction system for ERC-721 NFTs.
 * @dev Highest bid wins. Previous bidders are refunded on being outbid.
 *      Auction can be finalized after the deadline. If no valid bids, NFT returns to seller.
 */
contract NFTAuction is MarketplaceFees {
    /// @notice Auction status.
    enum AuctionStatus {
        None,
        Active,
        Settled,
        Cancelled
    }

    /// @notice Auction data.
    struct Auction {
        address seller;
        address nftContract;
        uint256 tokenId;
        uint256 startingPrice;
        uint256 highestBid;
        address highestBidder;
        uint64 endTime;
        AuctionStatus status;
    }

    /// @notice Mapping from auction ID to Auction.
    mapping(uint256 => Auction) public auctions;

    /// @notice Mapping from (nftContract => tokenId) to active auction ID (0 if none).
    mapping(address => mapping(uint256 => uint256)) public activeAuctionId;

    /// @notice Pending refunds for outbid bidders (bidder => amount).
    mapping(address => uint256) public pendingReturns;

    /// @notice Next auction ID (starts at 1).
    uint256 public nextAuctionId = 1;

    /// @notice Minimum auction duration (1 hour).
    uint64 public constant MIN_AUCTION_DURATION = 1 hours;

    /// @notice Maximum auction duration (30 days).
    uint64 public constant MAX_AUCTION_DURATION = 30 days;

    /// @notice Emitted when an auction is created.
    event AuctionCreated(
        uint256 indexed auctionId,
        address indexed seller,
        address indexed nftContract,
        uint256 tokenId,
        uint256 startingPrice,
        uint64 endTime
    );

    /// @notice Emitted when a bid is placed.
    event BidPlaced(uint256 indexed auctionId, address indexed bidder, uint256 amount);

    /// @notice Emitted when a previous bidder is outbid (refund pending).
    event BidRefunded(uint256 indexed auctionId, address indexed previousBidder, uint256 amount);

    /// @notice Emitted when an auction is finalized.
    event AuctionFinalized(
        uint256 indexed auctionId,
        address indexed winner,
        uint256 winningBid,
        uint256 platformFee,
        uint256 royaltyAmount
    );

    /// @notice Emitted when an auction is cancelled (only if no bids).
    event AuctionCancelled(uint256 indexed auctionId);

    /// @notice Emitted when a bidder withdraws a pending refund.
    event RefundWithdrawn(address indexed bidder, uint256 amount);

    /// @notice Custom errors.
    error NotTokenOwner();
    error NotApprovedForMarketplace();
    error AuctionNotActive();
    error AuctionNotEnded();
    error AuctionStillActive();
    error BidTooLow();
    error AuctionHasBids();
    error NotAuctionSeller();
    error InvalidStartingPrice();
    error InvalidDuration();
    error TokenAlreadyInAuction();
    error ZeroAddress();
    error NoPendingRefund();
    error CannotBidOnOwnAuction();
    error InvalidAuctionId();

    /**
     * @notice Deploys the auction module.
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
     * @notice Creates a new auction for an NFT.
     * @dev NFT is transferred to this contract for escrow.
     * @param nftContract ERC-721 contract address.
     * @param tokenId Token ID.
     * @param startingPrice Minimum first bid (can be 0).
     * @param duration Auction duration in seconds.
     * @return auctionId The new auction ID.
     */
    function createAuction(
        address nftContract,
        uint256 tokenId,
        uint256 startingPrice,
        uint64 duration
    ) external nonReentrant whenNotPaused returns (uint256 auctionId) {
        if (nftContract == address(0)) revert ZeroAddress();
        if (duration < MIN_AUCTION_DURATION || duration > MAX_AUCTION_DURATION) revert InvalidDuration();
        if (activeAuctionId[nftContract][tokenId] != 0) revert TokenAlreadyInAuction();

        IERC721 nft = IERC721(nftContract);
        if (nft.ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (!nft.isApprovedForAll(msg.sender, address(this)) && nft.getApproved(tokenId) != address(this)) {
            revert NotApprovedForMarketplace();
        }

        // Escrow the NFT
        nft.safeTransferFrom(msg.sender, address(this), tokenId);

        auctionId = nextAuctionId++;
        uint64 endTime = uint64(block.timestamp) + duration;

        auctions[auctionId] = Auction({
            seller: msg.sender,
            nftContract: nftContract,
            tokenId: tokenId,
            startingPrice: startingPrice,
            highestBid: 0,
            highestBidder: address(0),
            endTime: endTime,
            status: AuctionStatus.Active
        });
        activeAuctionId[nftContract][tokenId] = auctionId;

        emit AuctionCreated(auctionId, msg.sender, nftContract, tokenId, startingPrice, endTime);
    }

    /**
     * @notice Places a bid on an active auction.
     * @dev Must send more than the current highest bid (or at least startingPrice if first bid).
     *      Previous highest bidder receives a pending refund.
     * @param auctionId The auction to bid on.
     */
    function bid(uint256 auctionId) external payable nonReentrant whenNotPaused {
        Auction storage auction = auctions[auctionId];
        if (auction.status != AuctionStatus.Active) revert AuctionNotActive();
        if (block.timestamp >= auction.endTime) revert AuctionNotActive();
        if (msg.sender == auction.seller) revert CannotBidOnOwnAuction();

        uint256 minBid = auction.highestBid == 0 ? auction.startingPrice : auction.highestBid + 1;
        if (msg.value < minBid) revert BidTooLow();

        // Refund previous highest bidder (pending)
        if (auction.highestBidder != address(0)) {
            pendingReturns[auction.highestBidder] += auction.highestBid;
            emit BidRefunded(auctionId, auction.highestBidder, auction.highestBid);
        }

        auction.highestBid = msg.value;
        auction.highestBidder = msg.sender;

        emit BidPlaced(auctionId, msg.sender, msg.value);
    }

    /**
     * @notice Finalizes an ended auction.
     * @dev Anyone can call after endTime. Transfers NFT to winner (or back to seller if no bids).
     *      Pays platform fee, royalty (if ERC-2981), and remaining to seller.
     * @param auctionId The auction to finalize.
     */
    function finalizeAuction(uint256 auctionId) external nonReentrant whenNotPaused {
        Auction storage auction = auctions[auctionId];
        if (auction.status != AuctionStatus.Active) revert AuctionNotActive();
        if (block.timestamp < auction.endTime) revert AuctionStillActive();

        auction.status = AuctionStatus.Settled;
        activeAuctionId[auction.nftContract][auction.tokenId] = 0;

        address seller = auction.seller;
        address nftContract = auction.nftContract;
        uint256 tokenId = auction.tokenId;
        uint256 winningBid = auction.highestBid;
        address winner = auction.highestBidder;

        if (winner == address(0) || winningBid == 0) {
            // No valid bids — return NFT to seller
            IERC721(nftContract).safeTransferFrom(address(this), seller, tokenId);
            emit AuctionFinalized(auctionId, address(0), 0, 0, 0);
            return;
        }

        // Calculate fees and royalties
        uint256 platformFee = _calculatePlatformFee(winningBid);
        uint256 royaltyAmount = 0;
        address royaltyReceiver = address(0);

        if (IERC165(nftContract).supportsInterface(type(IERC2981).interfaceId)) {
            (royaltyReceiver, royaltyAmount) = IERC2981(nftContract).royaltyInfo(tokenId, winningBid);
            if (royaltyAmount + platformFee > winningBid) {
                royaltyAmount = winningBid > platformFee ? winningBid - platformFee : 0;
            }
        }

        uint256 sellerProceeds = winningBid - platformFee - royaltyAmount;

        // Transfer NFT to winner
        IERC721(nftContract).safeTransferFrom(address(this), winner, tokenId);

        // Pay royalty
        if (royaltyAmount > 0 && royaltyReceiver != address(0)) {
            _safeTransferETH(royaltyReceiver, royaltyAmount);
        }

        // Record platform fee
        _recordFee(platformFee);

        // Pay seller
        if (sellerProceeds > 0) {
            _safeTransferETH(seller, sellerProceeds);
        }

        emit AuctionFinalized(auctionId, winner, winningBid, platformFee, royaltyAmount);
    }

    /**
     * @notice Cancels an auction that has received no bids. Only seller may cancel.
     * @param auctionId The auction to cancel.
     */
    function cancelAuction(uint256 auctionId) external nonReentrant whenNotPaused {
        Auction storage auction = auctions[auctionId];
        if (auction.status != AuctionStatus.Active) revert AuctionNotActive();
        if (auction.seller != msg.sender) revert NotAuctionSeller();
        if (auction.highestBidder != address(0)) revert AuctionHasBids();

        auction.status = AuctionStatus.Cancelled;
        activeAuctionId[auction.nftContract][auction.tokenId] = 0;

        // Return NFT to seller
        IERC721(auction.nftContract).safeTransferFrom(address(this), auction.seller, auction.tokenId);

        emit AuctionCancelled(auctionId);
    }

    /**
     * @notice Withdraws pending refund from being outbid.
     */
    function withdrawRefund() external nonReentrant {
        uint256 amount = pendingReturns[msg.sender];
        if (amount == 0) revert NoPendingRefund();
        pendingReturns[msg.sender] = 0;
        _safeTransferETH(msg.sender, amount);
        emit RefundWithdrawn(msg.sender, amount);
    }

    /**
     * @notice Returns auction details.
     */
    function getAuction(uint256 auctionId) external view returns (Auction memory) {
        if (auctionId == 0 || auctionId >= nextAuctionId) revert InvalidAuctionId();
        return auctions[auctionId];
    }

    /**
     * @notice Required to receive NFTs via safeTransferFrom.
     */
    function onERC721Received(
        address,
        address,
        uint256,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC721Received.selector;
    }
}

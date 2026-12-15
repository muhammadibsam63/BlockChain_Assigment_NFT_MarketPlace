// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {MarketplaceFees} from "./MarketplaceFees.sol";

/**
 * @title NFTOffers
 * @author NFT Marketplace Protocol
 * @notice Allows users to make offers on ERC-721 NFTs. Owners can accept or reject.
 * @dev Offers are escrowed in ETH. Expired or cancelled offers can be withdrawn by the offerer.
 */
contract NFTOffers is MarketplaceFees {
    /// @notice Offer status.
    enum OfferStatus {
        None,
        Active,
        Accepted,
        Cancelled,
        Expired
    }

    /// @notice Offer data.
    struct Offer {
        address offerer;
        address nftContract;
        uint256 tokenId;
        uint256 amount;
        uint64 expiration;
        OfferStatus status;
    }

    /// @notice Mapping from offer ID to Offer.
    mapping(uint256 => Offer) public offers;

    /// @notice Next offer ID (starts at 1).
    uint256 public nextOfferId = 1;

    /// @notice Minimum offer duration (10 minutes).
    uint64 public constant MIN_OFFER_DURATION = 10 minutes;

    /// @notice Maximum offer duration (30 days).
    uint64 public constant MAX_OFFER_DURATION = 30 days;

    /// @notice Emitted when an offer is made.
    event OfferMade(
        uint256 indexed offerId,
        address indexed offerer,
        address indexed nftContract,
        uint256 tokenId,
        uint256 amount,
        uint64 expiration
    );

    /// @notice Emitted when an offer is accepted.
    event OfferAccepted(
        uint256 indexed offerId,
        address indexed acceptor,
        address indexed offerer,
        uint256 amount,
        uint256 platformFee,
        uint256 royaltyAmount
    );

    /// @notice Emitted when an offer is cancelled by the offerer.
    event OfferCancelled(uint256 indexed offerId);

    /// @notice Emitted when an offer is marked expired / withdrawn.
    event OfferWithdrawn(uint256 indexed offerId, address indexed offerer, uint256 amount);

    /// @notice Custom errors.
    error InvalidAmount();
    error InvalidDuration();
    error OfferNotActive();
    error OfferExpired();
    error NotOfferOfferer();
    error NotTokenOwner();
    error NotApprovedForMarketplace();
    error CannotOfferOnOwnNFT();
    error ZeroAddress();
    error InvalidOfferId();
    error OfferNotExpired();

    /**
     * @notice Deploys the offers module.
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
     * @notice Makes an offer on an NFT. ETH is escrowed.
     * @param nftContract ERC-721 contract.
     * @param tokenId Token ID.
     * @param duration How long the offer remains valid (seconds).
     * @return offerId The new offer ID.
     */
    function makeOffer(
        address nftContract,
        uint256 tokenId,
        uint64 duration
    ) external payable nonReentrant whenNotPaused returns (uint256 offerId) {
        if (nftContract == address(0)) revert ZeroAddress();
        if (msg.value == 0) revert InvalidAmount();
        if (duration < MIN_OFFER_DURATION || duration > MAX_OFFER_DURATION) revert InvalidDuration();

        address owner = IERC721(nftContract).ownerOf(tokenId);
        if (owner == msg.sender) revert CannotOfferOnOwnNFT();

        offerId = nextOfferId++;
        uint64 expiration = uint64(block.timestamp) + duration;

        offers[offerId] = Offer({
            offerer: msg.sender,
            nftContract: nftContract,
            tokenId: tokenId,
            amount: msg.value,
            expiration: expiration,
            status: OfferStatus.Active
        });

        emit OfferMade(offerId, msg.sender, nftContract, tokenId, msg.value, expiration);
    }

    /**
     * @notice Accepts an active, non-expired offer. Caller must own the NFT and approve the marketplace.
     * @dev Transfers NFT to offerer, pays platform fee + royalty + remaining to seller (acceptor).
     * @param offerId The offer to accept.
     */
    function acceptOffer(uint256 offerId) external nonReentrant whenNotPaused {
        Offer storage offer = offers[offerId];
        if (offer.status != OfferStatus.Active) revert OfferNotActive();
        if (block.timestamp > offer.expiration) revert OfferExpired();

        address nftContract = offer.nftContract;
        uint256 tokenId = offer.tokenId;
        address offerer = offer.offerer;
        uint256 amount = offer.amount;

        IERC721 nft = IERC721(nftContract);
        if (nft.ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (!nft.isApprovedForAll(msg.sender, address(this)) && nft.getApproved(tokenId) != address(this)) {
            revert NotApprovedForMarketplace();
        }

        // Effects
        offer.status = OfferStatus.Accepted;

        // Calculate fees and royalties
        uint256 platformFee = _calculatePlatformFee(amount);
        uint256 royaltyAmount = 0;
        address royaltyReceiver = address(0);

        if (IERC165(nftContract).supportsInterface(type(IERC2981).interfaceId)) {
            (royaltyReceiver, royaltyAmount) = IERC2981(nftContract).royaltyInfo(tokenId, amount);
            if (royaltyAmount + platformFee > amount) {
                royaltyAmount = amount > platformFee ? amount - platformFee : 0;
            }
        }

        uint256 sellerProceeds = amount - platformFee - royaltyAmount;

        // Interactions
        nft.safeTransferFrom(msg.sender, offerer, tokenId);

        if (royaltyAmount > 0 && royaltyReceiver != address(0)) {
            _safeTransferETH(royaltyReceiver, royaltyAmount);
        }

        _recordFee(platformFee);

        if (sellerProceeds > 0) {
            _safeTransferETH(msg.sender, sellerProceeds);
        }

        emit OfferAccepted(offerId, msg.sender, offerer, amount, platformFee, royaltyAmount);
    }

    /**
     * @notice Cancels an active offer. Only the offerer may cancel. Refunds the escrowed ETH.
     * @param offerId The offer to cancel.
     */
    function cancelOffer(uint256 offerId) external nonReentrant whenNotPaused {
        Offer storage offer = offers[offerId];
        if (offer.status != OfferStatus.Active) revert OfferNotActive();
        if (offer.offerer != msg.sender) revert NotOfferOfferer();

        offer.status = OfferStatus.Cancelled;
        uint256 amount = offer.amount;

        _safeTransferETH(msg.sender, amount);

        emit OfferCancelled(offerId);
    }

    /**
     * @notice Withdraws an expired offer. Only the offerer may withdraw.
     * @param offerId The expired offer.
     */
    function withdrawExpiredOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = offers[offerId];
        if (offer.status != OfferStatus.Active) revert OfferNotActive();
        if (block.timestamp <= offer.expiration) revert OfferNotExpired();
        if (offer.offerer != msg.sender) revert NotOfferOfferer();

        offer.status = OfferStatus.Expired;
        uint256 amount = offer.amount;

        _safeTransferETH(msg.sender, amount);

        emit OfferWithdrawn(offerId, msg.sender, amount);
    }

    /**
     * @notice Returns offer details.
     */
    function getOffer(uint256 offerId) external view returns (Offer memory) {
        if (offerId == 0 || offerId >= nextOfferId) revert InvalidOfferId();
        return offers[offerId];
    }

    /**
     * @notice Checks whether an offer is still valid (active and not expired).
     */
    function isOfferValid(uint256 offerId) external view returns (bool) {
        Offer storage offer = offers[offerId];
        return offer.status == OfferStatus.Active && block.timestamp <= offer.expiration;
    }
}

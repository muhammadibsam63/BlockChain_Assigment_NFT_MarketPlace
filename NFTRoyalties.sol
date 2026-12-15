// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title NFTRoyalties
 * @author NFT Marketplace Protocol
 * @notice Implements ERC-2981 royalty standard with configurable default and per-token royalties.
 * @dev Royalty percentage is stored in basis points. Maximum royalty is 10% (1000 bp).
 *      This contract is intended to be inherited by NFT collections.
 *      Marketplace contracts calculate and pay royalties based on this standard when supported;
 *      they do not enforce royalties on external collections that do not implement ERC-2981.
 */
abstract contract NFTRoyalties is ERC2981, Ownable {
    /// @notice Maximum royalty fee in basis points (10%).
    uint96 public constant MAX_ROYALTY_BPS = 1000;

    /// @notice Emitted when the default royalty is updated.
    event DefaultRoyaltyUpdated(address indexed receiver, uint96 feeNumerator);

    /// @notice Emitted when a token royalty is updated.
    event TokenRoyaltyUpdated(uint256 indexed tokenId, address indexed receiver, uint96 feeNumerator);

    /// @notice Custom error for royalty exceeding maximum.
    error RoyaltyTooHigh();

    /// @notice Custom error for zero address.
    error ZeroAddress();

    /**
     * @notice Initializes the contract with an owner.
     * @param initialOwner Address that can configure royalties.
     */
    constructor(address initialOwner) Ownable(initialOwner) {
        if (initialOwner == address(0)) revert ZeroAddress();
    }

    /**
     * @notice Sets the default royalty for the entire collection.
     * @param receiver Address that receives royalties.
     * @param feeNumerator Royalty fee in basis points (out of 10_000).
     */
    function setDefaultRoyalty(address receiver, uint96 feeNumerator) external onlyOwner {
        if (receiver == address(0)) revert ZeroAddress();
        if (feeNumerator > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        _setDefaultRoyalty(receiver, feeNumerator);
        emit DefaultRoyaltyUpdated(receiver, feeNumerator);
    }

    /**
     * @notice Sets royalty information for a specific token.
     * @param tokenId The token ID.
     * @param receiver Address that receives royalties.
     * @param feeNumerator Royalty fee in basis points.
     */
    function setTokenRoyalty(uint256 tokenId, address receiver, uint96 feeNumerator) external onlyOwner {
        if (receiver == address(0)) revert ZeroAddress();
        if (feeNumerator > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        _setTokenRoyalty(tokenId, receiver, feeNumerator);
        emit TokenRoyaltyUpdated(tokenId, receiver, feeNumerator);
    }

    /**
     * @notice Deletes the default royalty information.
     */
    function deleteDefaultRoyalty() external onlyOwner {
        _deleteDefaultRoyalty();
        emit DefaultRoyaltyUpdated(address(0), 0);
    }

    /**
     * @notice Resets royalty information for a specific token (falls back to default).
     * @param tokenId The token ID.
     */
    function resetTokenRoyalty(uint256 tokenId) external onlyOwner {
        _resetTokenRoyalty(tokenId);
        emit TokenRoyaltyUpdated(tokenId, address(0), 0);
    }

    /**
     * @notice Returns royalty information for a sale.
     * @dev Overrides ERC2981.royaltyInfo. Used by marketplace for calculation.
     * @param tokenId The token being sold.
     * @param salePrice The sale price in wei.
     * @return receiver The royalty receiver.
     * @return royaltyAmount The royalty amount in wei.
     */
    function royaltyInfo(
        uint256 tokenId,
        uint256 salePrice
    ) public view virtual override returns (address receiver, uint256 royaltyAmount) {
        return super.royaltyInfo(tokenId, salePrice);
    }

    /**
     * @notice Supports ERC-2981 interface.
     */
    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}

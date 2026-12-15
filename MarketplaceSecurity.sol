// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {MarketplaceAccessControl} from "./MarketplaceAccessControl.sol";

/**
 * @title MarketplaceSecurity
 * @author NFT Marketplace Protocol
 * @notice Provides reentrancy protection, pausability, and secure transfer helpers.
 * @dev Inherits ReentrancyGuard and Pausable. Uses role-based pausing.
 */
abstract contract MarketplaceSecurity is ReentrancyGuard, Pausable, MarketplaceAccessControl {
    /// @notice Custom error when an operation is attempted while paused.
    error ContractPaused();

    /// @notice Custom error for failed ETH transfers.
    error ETHTransferFailed();

    /// @notice Custom error for failed NFT transfers.
    error NFTTransferFailed();

    /// @notice Custom error for zero amount.
    error ZeroAmount();

    /**
     * @notice Initializes MarketplaceSecurity with the given owner.
     * @param initialOwner Address that receives admin and ownership roles.
     */
    constructor(address initialOwner) MarketplaceAccessControl(initialOwner) {}

    /**
     * @notice Pauses the contract. Restricted to PAUSER_ROLE.
     */
    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    /**
     * @notice Unpauses the contract. Restricted to PAUSER_ROLE.
     */
    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }

    /**
     * @notice Safely transfers ETH to a recipient using call.
     * @dev Follows Checks-Effects-Interactions. Reverts on failure.
     * @param to Recipient address.
     * @param amount Amount of ETH to transfer (in wei).
     */
    function _safeTransferETH(address to, uint256 amount) internal {
        if (amount == 0) return;
        if (to == address(0)) revert ZeroAddress();
        (bool success, ) = to.call{value: amount}("");
        if (!success) revert ETHTransferFailed();
    }

    /**
     * @notice Modifier that reverts if the contract is paused.
     */
    modifier whenNotPausedCustom() {
        if (paused()) revert ContractPaused();
        _;
    }
}

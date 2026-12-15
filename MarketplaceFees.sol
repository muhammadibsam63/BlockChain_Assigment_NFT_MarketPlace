// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {MarketplaceSecurity} from "./MarketplaceSecurity.sol";

/**
 * @title MarketplaceFees
 * @author NFT Marketplace Protocol
 * @notice Manages platform fees, fee recipient, and fee withdrawals.
 * @dev Fee is expressed in basis points (1 bp = 0.01%). Maximum fee is 10% (1000 bp).
 */
abstract contract MarketplaceFees is MarketplaceSecurity {
    /// @notice Platform fee in basis points (e.g. 250 = 2.5%).
    uint96 public platformFeeBps;

    /// @notice Address that receives accumulated platform fees.
    address public feeRecipient;

    /// @notice Maximum allowed platform fee in basis points (10%).
    uint96 public constant MAX_PLATFORM_FEE_BPS = 1000;

    /// @notice Accumulated fees available for withdrawal (in wei).
    uint256 public accumulatedFees;

    /// @notice Emitted when the platform fee is updated.
    event PlatformFeeUpdated(uint96 oldFeeBps, uint96 newFeeBps);

    /// @notice Emitted when the fee recipient is updated.
    event FeeRecipientUpdated(address indexed oldRecipient, address indexed newRecipient);

    /// @notice Emitted when fees are withdrawn.
    event FeesWithdrawn(address indexed recipient, uint256 amount);

    /// @notice Custom error for fee exceeding maximum.
    error FeeTooHigh();

    /// @notice Custom error when there are no fees to withdraw.
    error NoFeesToWithdraw();

    /**
     * @notice Initializes fee configuration.
     * @param initialOwner Owner and admin.
     * @param initialFeeBps Initial platform fee in basis points.
     * @param initialFeeRecipient Initial fee recipient address.
     */
    constructor(
        address initialOwner,
        uint96 initialFeeBps,
        address initialFeeRecipient
    ) MarketplaceSecurity(initialOwner) {
        if (initialFeeBps > MAX_PLATFORM_FEE_BPS) revert FeeTooHigh();
        if (initialFeeRecipient == address(0)) revert ZeroAddress();
        platformFeeBps = initialFeeBps;
        feeRecipient = initialFeeRecipient;
    }

    /**
     * @notice Updates the platform fee. Restricted to FEE_MANAGER_ROLE.
     * @param newFeeBps New fee in basis points. Must be <= MAX_PLATFORM_FEE_BPS.
     */
    function setPlatformFee(uint96 newFeeBps) external onlyRole(FEE_MANAGER_ROLE) {
        if (newFeeBps > MAX_PLATFORM_FEE_BPS) revert FeeTooHigh();
        uint96 oldFee = platformFeeBps;
        platformFeeBps = newFeeBps;
        emit PlatformFeeUpdated(oldFee, newFeeBps);
    }

    /**
     * @notice Updates the fee recipient. Restricted to FEE_MANAGER_ROLE.
     * @param newRecipient New fee recipient address.
     */
    function setFeeRecipient(address newRecipient) external onlyRole(FEE_MANAGER_ROLE) {
        if (newRecipient == address(0)) revert ZeroAddress();
        address oldRecipient = feeRecipient;
        feeRecipient = newRecipient;
        emit FeeRecipientUpdated(oldRecipient, newRecipient);
    }

    /**
     * @notice Withdraws accumulated platform fees to the fee recipient.
     * @dev Uses Checks-Effects-Interactions and nonReentrant.
     */
    function withdrawFees() external nonReentrant onlyRole(FEE_MANAGER_ROLE) {
        uint256 amount = accumulatedFees;
        if (amount == 0) revert NoFeesToWithdraw();
        accumulatedFees = 0;
        _safeTransferETH(feeRecipient, amount);
        emit FeesWithdrawn(feeRecipient, amount);
    }

    /**
     * @notice Calculates the platform fee for a given sale price.
     * @param price Sale price in wei.
     * @return fee The platform fee amount in wei.
     */
    function _calculatePlatformFee(uint256 price) internal view returns (uint256 fee) {
        fee = (price * platformFeeBps) / 10_000;
    }

    /**
     * @notice Records a platform fee (adds to accumulatedFees).
     * @param fee Amount of fee in wei.
     */
    function _recordFee(uint256 fee) internal {
        if (fee > 0) {
            accumulatedFees += fee;
        }
    }
}

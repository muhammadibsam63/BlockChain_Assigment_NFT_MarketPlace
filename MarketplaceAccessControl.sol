// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title MarketplaceAccessControl
 * @author NFT Marketplace Protocol
 * @notice Role-based access control and ownership management for the marketplace.
 * @dev Combines OpenZeppelin AccessControl with Ownable for flexible permissions.
 */
contract MarketplaceAccessControl is AccessControl, Ownable {
    /// @notice Role identifier for marketplace administrators.
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");

    /// @notice Role identifier for fee managers.
    bytes32 public constant FEE_MANAGER_ROLE = keccak256("FEE_MANAGER_ROLE");

    /// @notice Role identifier for pausers.
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    /// @notice Emitted when a role is granted.
    event RoleGrantedCustom(bytes32 indexed role, address indexed account, address indexed sender);

    /// @notice Emitted when a role is revoked.
    event RoleRevokedCustom(bytes32 indexed role, address indexed account, address indexed sender);

    /**
     * @notice Initializes the contract and grants DEFAULT_ADMIN_ROLE and ADMIN_ROLE to the deployer.
     * @param initialOwner The address that will own the contract and receive admin roles.
     */
    constructor(address initialOwner) Ownable(initialOwner) {
        if (initialOwner == address(0)) revert ZeroAddress();
        _grantRole(DEFAULT_ADMIN_ROLE, initialOwner);
        _grantRole(ADMIN_ROLE, initialOwner);
        _grantRole(FEE_MANAGER_ROLE, initialOwner);
        _grantRole(PAUSER_ROLE, initialOwner);
    }

    /// @notice Custom error for zero address.
    error ZeroAddress();

    /// @notice Custom error for unauthorized access.
    error Unauthorized();

    /**
     * @notice Grants a role to an account. Restricted to DEFAULT_ADMIN_ROLE.
     * @param role The role to grant.
     * @param account The account to receive the role.
     */
    function grantRole(bytes32 role, address account) public override onlyRole(DEFAULT_ADMIN_ROLE) {
        if (account == address(0)) revert ZeroAddress();
        super.grantRole(role, account);
        emit RoleGrantedCustom(role, account, msg.sender);
    }

    /**
     * @notice Revokes a role from an account. Restricted to DEFAULT_ADMIN_ROLE.
     * @param role The role to revoke.
     * @param account The account to lose the role.
     */
    function revokeRole(bytes32 role, address account) public override onlyRole(DEFAULT_ADMIN_ROLE) {
        super.revokeRole(role, account);
        emit RoleRevokedCustom(role, account, msg.sender);
    }

    /**
     * @notice Checks whether an account has the ADMIN_ROLE.
     * @param account The address to check.
     * @return True if the account has ADMIN_ROLE.
     */
    function isAdmin(address account) external view returns (bool) {
        return hasRole(ADMIN_ROLE, account);
    }

    /**
     * @notice Checks whether an account has the FEE_MANAGER_ROLE.
     * @param account The address to check.
     * @return True if the account has FEE_MANAGER_ROLE.
     */
    function isFeeManager(address account) external view returns (bool) {
        return hasRole(FEE_MANAGER_ROLE, account);
    }

    /**
     * @notice Checks whether an account has the PAUSER_ROLE.
     * @param account The address to check.
     * @return True if the account has PAUSER_ROLE.
     */
    function isPauser(address account) external view returns (bool) {
        return hasRole(PAUSER_ROLE, account);
    }
}

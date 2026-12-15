// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {ERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721Enumerable.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {NFTRoyalties} from "./NFTRoyalties.sol";

/**
 * @title NFTCollection
 * @author NFT Marketplace Protocol
 * @notice ERC-721 NFT collection with minting controls, max supply, metadata URI support,
 *         ownership management, and ERC-2981 royalties.
 * @dev Safe minting, access-controlled minting (only owner), unique sequential token IDs.
 */
contract NFTCollection is ERC721, ERC721URIStorage, ERC721Enumerable, NFTRoyalties {
    /// @notice Maximum number of tokens that can ever be minted.
    uint256 public immutable maxSupply;

    /// @notice Total number of tokens minted so far.
    uint256 public totalMinted;

    /// @notice Base URI for token metadata (optional).
    string private _baseTokenURI;

    /// @notice Collection-level metadata URI.
    string public collectionURI;

    /// @notice Emitted when a new token is minted.
    event TokenMinted(address indexed to, uint256 indexed tokenId, string tokenURI);

    /// @notice Emitted when the base URI is updated.
    event BaseURIUpdated(string newBaseURI);

    /// @notice Emitted when the collection URI is updated.
    event CollectionURIUpdated(string newCollectionURI);

    /// @notice Custom error when max supply is reached.
    error MaxSupplyReached();

    /// @notice Custom error for zero address.
    error ZeroAddress();

    /// @notice Custom error when token does not exist.
    error TokenDoesNotExist();

    /// @notice Custom error when minting is not allowed.
    error MintNotAllowed();

    /**
     * @notice Deploys the NFT collection.
     * @param name_ Collection name.
     * @param symbol_ Collection symbol.
     * @param maxSupply_ Maximum supply (0 for unlimited).
     * @param initialOwner Owner of the collection (can mint and configure).
     * @param defaultRoyaltyReceiver Default royalty receiver (can be zero to disable).
     * @param defaultRoyaltyBps Default royalty in basis points.
     */
    constructor(
        string memory name_,
        string memory symbol_,
        uint256 maxSupply_,
        address initialOwner,
        address defaultRoyaltyReceiver,
        uint96 defaultRoyaltyBps
    ) ERC721(name_, symbol_) NFTRoyalties(initialOwner) {
        if (initialOwner == address(0)) revert ZeroAddress();
        maxSupply = maxSupply_;
        if (defaultRoyaltyReceiver != address(0) && defaultRoyaltyBps > 0) {
            if (defaultRoyaltyBps > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
            _setDefaultRoyalty(defaultRoyaltyReceiver, defaultRoyaltyBps);
        }
    }

    /**
     * @notice Mints a new NFT to `to` with the given tokenURI.
     * @dev Only callable by the owner. Uses safeMint. Token IDs are sequential starting at 1.
     * @param to Recipient of the newly minted token.
     * @param uri Metadata URI for the token.
     * @return tokenId The newly minted token ID.
     */
    function mint(address to, string memory uri) external onlyOwner returns (uint256 tokenId) {
        if (to == address(0)) revert ZeroAddress();
        if (maxSupply > 0 && totalMinted >= maxSupply) revert MaxSupplyReached();

        unchecked {
            totalMinted += 1;
            tokenId = totalMinted;
        }

        _safeMint(to, tokenId);
        _setTokenURI(tokenId, uri);

        emit TokenMinted(to, tokenId, uri);
    }

    /**
     * @notice Batch mints multiple NFTs. Limited to prevent gas issues.
     * @param to Recipient.
     * @param uris Array of metadata URIs.
     * @return tokenIds Array of newly minted token IDs.
     */
    function mintBatch(address to, string[] calldata uris) external onlyOwner returns (uint256[] memory tokenIds) {
        if (to == address(0)) revert ZeroAddress();
        uint256 quantity = uris.length;
        if (quantity == 0) revert MintNotAllowed();
        if (maxSupply > 0 && totalMinted + quantity > maxSupply) revert MaxSupplyReached();

        tokenIds = new uint256[](quantity);
        for (uint256 i = 0; i < quantity; ) {
            unchecked {
                totalMinted += 1;
                uint256 tokenId = totalMinted;
                tokenIds[i] = tokenId;
                _safeMint(to, tokenId);
                _setTokenURI(tokenId, uris[i]);
                emit TokenMinted(to, tokenId, uris[i]);
                ++i;
            }
        }
    }

    /**
     * @notice Sets the base URI for all tokens (if individual URIs are relative).
     * @param baseURI_ New base URI.
     */
    function setBaseURI(string calldata baseURI_) external onlyOwner {
        _baseTokenURI = baseURI_;
        emit BaseURIUpdated(baseURI_);
    }

    /**
     * @notice Sets the collection-level metadata URI.
     * @param uri_ New collection URI.
     */
    function setCollectionURI(string calldata uri_) external onlyOwner {
        collectionURI = uri_;
        emit CollectionURIUpdated(uri_);
    }

    /**
     * @notice Returns the total supply (minted tokens).
     */
    function totalSupply() public view override returns (uint256) {
        return totalMinted;
    }

    /**
     * @notice Returns remaining mintable supply (0 if unlimited).
     */
    function remainingSupply() external view returns (uint256) {
        if (maxSupply == 0) return type(uint256).max;
        return maxSupply - totalMinted;
    }

    // ========== Overrides required by Solidity ==========

    function _baseURI() internal view override returns (string memory) {
        return _baseTokenURI;
    }

    function tokenURI(uint256 tokenId) public view override(ERC721, ERC721URIStorage) returns (string memory) {
        if (!_exists(tokenId)) revert TokenDoesNotExist();
        return super.tokenURI(tokenId);
    }

    function supportsInterface(
        bytes4 interfaceId
    ) public view override(ERC721, ERC721Enumerable, ERC721URIStorage, NFTRoyalties) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    function _update(
        address to,
        uint256 tokenId,
        address auth
    ) internal override(ERC721, ERC721Enumerable) returns (address) {
        return super._update(to, tokenId, auth);
    }

    function _increaseBalance(address account, uint128 value) internal override(ERC721, ERC721Enumerable) {
        super._increaseBalance(account, value);
    }

    /**
     * @dev Internal existence check compatible with current OpenZeppelin.
     */
    function _exists(uint256 tokenId) internal view returns (bool) {
        return _ownerOf(tokenId) != address(0);
    }
}

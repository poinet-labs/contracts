// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/// A non-transferable record that this wallet held a SPACE ID Agent ID at verification.
contract PoinetAgentBadge is ERC721 {
    IERC721 public immutable registry;

    error InvalidRegistry();
    error AgentIdRequired();
    error AlreadyVerified();
    error NonTransferable();

    event AgentVerified(address indexed wallet, uint256 indexed tokenId);

    constructor(
        IERC721 registry_
    ) ERC721("poinet.si Verified Agent", "POINETAGENT") {
        if (address(registry_).code.length == 0) revert InvalidRegistry();
        registry = registry_;
    }

    function status(
        address wallet
    ) external view returns (bool holdsAgentId, bool verified) {
        return (registry.balanceOf(wallet) > 0, balanceOf(wallet) > 0);
    }

    function verify() external {
        if (balanceOf(msg.sender) != 0) revert AlreadyVerified();
        if (registry.balanceOf(msg.sender) == 0) revert AgentIdRequired();
        uint256 id = uint160(msg.sender);
        _safeMint(msg.sender, id);
        emit AgentVerified(msg.sender, id);
    }

    function _update(
        address to,
        uint256 id,
        address auth
    ) internal override returns (address) {
        if (_ownerOf(id) != address(0)) revert NonTransferable();
        return super._update(to, id, auth);
    }
}

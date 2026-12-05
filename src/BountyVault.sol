// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {
    IERC20,
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface ISolverRegistry {
    function solverOf(bytes32 id) external view returns (address);
}

/// Holds ERC-20 rewards for all problems of one market.
contract BountyVault {
    using SafeERC20 for IERC20;

    ISolverRegistry public immutable market;
    mapping(bytes32 => mapping(address => uint256)) public bountyBalances;
    mapping(address => uint256) public totalLiability;

    error OnlyMarket();
    error InvalidReward();

    constructor() {
        market = ISolverRegistry(msg.sender);
    }

    modifier onlyMarket() {
        if (msg.sender != address(market)) revert OnlyMarket();
        _;
    }

    /// The market transfers directly from the sponsor and verifies the received amount before crediting.
    function credit(
        bytes32 id,
        address token,
        uint256 amount
    ) external onlyMarket {
        bountyBalances[id][token] += amount;
        totalLiability[token] += amount;
    }

    function claim(
        bytes32 id,
        address token,
        address claimant,
        address recipient
    ) external onlyMarket returns (uint256 amount) {
        amount = bountyBalances[id][token];
        if (market.solverOf(id) != claimant || amount == 0)
            revert InvalidReward();
        bountyBalances[id][token] = 0;
        totalLiability[token] -= amount;
        IERC20(token).safeTransfer(recipient, amount);
    }
}

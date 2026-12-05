// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {
    IERC20,
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";

/// Holds protocol income. The zero token address denotes native BNB.
contract Treasury is AccessControl {
    using SafeERC20 for IERC20;

    event Withdrawn(
        address indexed token,
        address indexed recipient,
        uint256 amount
    );

    error InvalidAddress();

    constructor(address admin) {
        if (admin == address(0)) revert InvalidAddress();
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    receive() external payable {}

    function withdraw(
        address token,
        address payable recipient,
        uint256 amount
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (recipient == address(0)) revert InvalidAddress();
        if (token == address(0)) {
            Address.sendValue(recipient, amount);
        } else {
            IERC20(token).safeTransfer(recipient, amount);
        }
        emit Withdrawn(token, recipient, amount);
    }
}

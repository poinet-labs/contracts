// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {BountyVault, ISolverRegistry} from "./BountyVault.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {
    ReentrancyGuard
} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {
    IERC20,
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract ProofMarket is
    AccessControl,
    EIP712,
    ReentrancyGuard,
    ISolverRegistry
{
    using SafeERC20 for IERC20;

    enum ProblemStatus {
        None,
        Open,
        Resolved
    }

    struct Problem {
        bytes32 statementHash;
        address proposer;
        address solver;
        bytes32 proofHash;
        ProblemStatus status;
    }

    struct AssetConfig {
        bool feeEnabled;
        bool bountyEnabled;
        uint256 createFee;
        uint256 minBounty;
    }

    struct PublishPermit {
        bytes32 problemId;
        bytes32 statementHash;
        address proposer;
        address feeToken;
        uint256 feeAmount;
        address bountyToken;
        uint256 initialBounty;
        uint256 deadline;
    }

    bytes32 public constant PUBLISH_SIGNER_ROLE =
        keccak256("PUBLISH_SIGNER_ROLE");
    bytes32 public constant IMPORTER_ROLE = keccak256("IMPORTER_ROLE");
    bytes32 public constant VERIFIER_ROLE = keccak256("VERIFIER_ROLE");
    bytes32 public constant PUBLISH_TYPEHASH =
        keccak256(
            "PublishPermit(bytes32 problemId,bytes32 statementHash,address proposer,address feeToken,uint256 feeAmount,address bountyToken,uint256 initialBounty,uint256 deadline)"
        );

    BountyVault public immutable bountyVault;
    address public treasury;
    bool public requireInitialBounty;
    mapping(address => AssetConfig) public assets;
    mapping(bytes32 => Problem) public problems;

    event ProblemCreated(
        bytes32 indexed id,
        address indexed proposer,
        bytes32 statementHash,
        address feeToken,
        uint256 feeAmount
    );
    event BountyAdded(
        bytes32 indexed id,
        address indexed sponsor,
        address indexed token,
        uint256 amount
    );
    event ProblemResolved(
        bytes32 indexed id,
        address indexed solver,
        bytes32 proofHash
    );
    event RewardClaimed(
        bytes32 indexed id,
        address indexed solver,
        address indexed token,
        address recipient,
        uint256 amount
    );
    event AssetConfigUpdated(
        address indexed token,
        bool feeEnabled,
        bool bountyEnabled,
        uint256 createFee,
        uint256 minBounty
    );
    event TreasuryUpdated(address indexed treasury);
    event InitialBountyRequirementUpdated(bool required);

    error InvalidAddress();
    error InvalidPermit();
    error InvalidClaimant();
    error InvalidProblem();
    error InvalidAsset();
    error InvalidBounty();
    error InvalidBatch();

    constructor(address admin, address treasury_) EIP712("ProofMarket", "1") {
        if (admin == address(0)) revert InvalidAddress();
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        bountyVault = new BountyVault();
        _setTreasury(treasury_);
    }

    function setAssetConfig(
        address token,
        AssetConfig calldata config
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (token == address(0) ? config.bountyEnabled : token.code.length == 0)
            revert InvalidAsset();
        if (config.feeEnabled && config.createFee == 0) revert InvalidAsset();
        assets[token] = config;
        emit AssetConfigUpdated(
            token,
            config.feeEnabled,
            config.bountyEnabled,
            config.createFee,
            config.minBounty
        );
    }

    function setTreasury(
        address recipient
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _setTreasury(recipient);
    }

    function _setTreasury(address recipient) private {
        if (
            recipient.code.length == 0 ||
            recipient == address(this) ||
            recipient == address(bountyVault)
        ) revert InvalidAddress();
        treasury = recipient;
        emit TreasuryUpdated(recipient);
    }

    function setRequireInitialBounty(
        bool required
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        requireInitialBounty = required;
        emit InitialBountyRequirementUpdated(required);
    }

    function createProblem(
        PublishPermit calldata p,
        bytes calldata signature
    ) external payable nonReentrant {
        if (p.proposer != msg.sender || block.timestamp > p.deadline)
            revert InvalidPermit();
        bytes32 digest = _hashTypedDataV4(
            keccak256(abi.encode(PUBLISH_TYPEHASH, p))
        );
        _checkRole(PUBLISH_SIGNER_ROLE, ECDSA.recover(digest, signature));
        AssetConfig storage fee = assets[p.feeToken];
        if (!fee.feeEnabled || fee.createFee != p.feeAmount)
            revert InvalidAsset();
        if (requireInitialBounty && p.initialBounty == 0)
            revert InvalidBounty();
        _register(p.problemId, p.statementHash, msg.sender);
        if (p.feeToken == address(0)) {
            if (msg.value != p.feeAmount) revert InvalidAsset();
            Address.sendValue(payable(treasury), msg.value);
        } else {
            if (msg.value != 0) revert InvalidAsset();
            IERC20(p.feeToken).safeTransferFrom(
                msg.sender,
                treasury,
                p.feeAmount
            );
        }
        emit ProblemCreated(
            p.problemId,
            msg.sender,
            p.statementHash,
            p.feeToken,
            p.feeAmount
        );
        if (p.initialBounty > 0)
            _deposit(p.problemId, p.bountyToken, p.initialBounty);
    }

    function batchRegister(
        bytes32[] calldata ids,
        bytes32[] calldata statementHashes
    ) external onlyRole(IMPORTER_ROLE) {
        if (ids.length == 0 || ids.length != statementHashes.length)
            revert InvalidBatch();
        for (uint256 i; i < ids.length; ++i) {
            _register(ids[i], statementHashes[i], address(0));
            emit ProblemCreated(
                ids[i],
                address(0),
                statementHashes[i],
                address(0),
                0
            );
        }
    }

    function _register(
        bytes32 id,
        bytes32 statementHash,
        address proposer
    ) private {
        if (
            id == bytes32(0) ||
            statementHash == bytes32(0) ||
            problems[id].status != ProblemStatus.None
        ) {
            revert InvalidProblem();
        }
        problems[id] = Problem(
            statementHash,
            proposer,
            address(0),
            bytes32(0),
            ProblemStatus.Open
        );
    }

    function addBounty(
        bytes32 id,
        address token,
        uint256 amount
    ) external nonReentrant {
        if (problems[id].status != ProblemStatus.Open) revert InvalidProblem();
        _deposit(id, token, amount);
    }

    function _deposit(bytes32 id, address token, uint256 amount) private {
        AssetConfig storage config = assets[token];
        if (!config.bountyEnabled || amount == 0 || amount < config.minBounty)
            revert InvalidBounty();
        address vault = address(bountyVault);
        uint256 beforeBalance = IERC20(token).balanceOf(vault);
        IERC20(token).safeTransferFrom(msg.sender, vault, amount);
        if (IERC20(token).balanceOf(vault) - beforeBalance != amount)
            revert InvalidBounty();
        bountyVault.credit(id, token, amount);
        emit BountyAdded(id, msg.sender, token, amount);
    }

    function resolve(
        bytes32 id,
        address solver,
        bytes32 proofHash
    ) external onlyRole(VERIFIER_ROLE) {
        Problem storage p = problems[id];
        if (
            p.status != ProblemStatus.Open ||
            solver == address(0) ||
            proofHash == bytes32(0)
        ) revert InvalidProblem();
        p.solver = solver;
        p.proofHash = proofHash;
        p.status = ProblemStatus.Resolved;
        emit ProblemResolved(id, solver, proofHash);
    }

    function solverOf(bytes32 id) external view returns (address) {
        return problems[id].solver;
    }

    function bountyBalances(
        bytes32 id,
        address token
    ) external view returns (uint256) {
        return bountyVault.bountyBalances(id, token);
    }

    function totalLiability(address token) external view returns (uint256) {
        return bountyVault.totalLiability(token);
    }

    function claimReward(bytes32 id, address token) external nonReentrant {
        _checkClaimant(id);
        _claim(id, token, msg.sender);
    }

    function claimRewardTo(
        bytes32 id,
        address token,
        address recipient
    ) external nonReentrant {
        _checkClaimant(id);
        if (recipient == address(0)) revert InvalidAddress();
        _claim(id, token, recipient);
    }

    function claimRewards(
        bytes32 id,
        address[] calldata tokens
    ) external nonReentrant {
        if (tokens.length == 0 || tokens.length > 64) revert InvalidBatch();
        _checkClaimant(id);
        for (uint256 i; i < tokens.length; ++i) {
            _claim(id, tokens[i], msg.sender);
        }
    }

    function _checkClaimant(bytes32 id) private view {
        Problem storage p = problems[id];
        if (p.solver != msg.sender) revert InvalidClaimant();
    }

    function _claim(bytes32 id, address token, address recipient) private {
        uint256 amount = bountyVault.claim(id, token, msg.sender, recipient);
        emit RewardClaimed(id, msg.sender, token, recipient, amount);
    }
}

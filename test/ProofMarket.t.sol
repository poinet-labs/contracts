// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {PoinetAgentBadge} from "../src/PoinetAgentBadge.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {ProofMarket} from "../src/ProofMarket.sol";
import {Treasury} from "../src/Treasury.sol";
import {BountyVault} from "../src/BountyVault.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface Vm {
    function addr(uint256 key) external returns (address);
    function sign(uint256 key, bytes32 digest) external returns (uint8, bytes32, bytes32);
    function prank(address sender) external;
    function expectRevert() external;
    function deal(address wallet, uint256 balance) external;
    function warp(uint256 time) external;
}

contract TestToken is ERC20 {
    constructor() ERC20("Test", "T") {
        _mint(msg.sender, type(uint128).max);
    }
}

contract ProofMarketTest {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 constant SIGNER = 11;
    address constant SOLVER = address(0x123);
    Treasury treasury;
    address payable constant RECIPIENT = payable(address(0x456));
    bytes32 constant ID = bytes32(uint256(1));
    bytes32 constant STATEMENT = keccak256("statement");

    ProofMarket market;
    TestToken a;
    TestToken b;

    function setUp() public {
        treasury = new Treasury(address(this));
        market = new ProofMarket(address(this), address(treasury));
        market.grantRole(market.PUBLISH_SIGNER_ROLE(), vm.addr(SIGNER));
        market.grantRole(market.VERIFIER_ROLE(), address(this));
        market.grantRole(market.IMPORTER_ROLE(), address(this));
        a = new TestToken();
        b = new TestToken();
        market.setAssetConfig(address(a), ProofMarket.AssetConfig(true, true, 3, 1));
        market.setAssetConfig(address(b), ProofMarket.AssetConfig(false, true, 0, 5));
        a.approve(address(market), type(uint256).max);
        b.approve(address(market), type(uint256).max);
    }

    function permit() internal view returns (ProofMarket.PublishPermit memory) {
        return
            ProofMarket.PublishPermit(
                ID, STATEMENT, address(this), address(a), 3, address(b), 5, block.timestamp + 60
            );
    }

    function signature(ProofMarket.PublishPermit memory p) internal returns (bytes memory) {
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("ProofMarket"),
                keccak256("1"),
                block.chainid,
                market
            )
        );
        bytes32 body = keccak256(abi.encode(market.PUBLISH_TYPEHASH(), p));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER, keccak256(abi.encodePacked(hex"1901", domain, body)));
        return abi.encodePacked(r, s, v);
    }

    function testFuzzSponsorAndSolver(uint96 extra) public {
        ProofMarket.PublishPermit memory p = permit();
        market.createProblem(p, signature(p));
        require(a.balanceOf(address(treasury)) == 3 && market.totalLiability(address(b)) == 5);
        uint256 amount = uint256(extra) + 1;
        market.addBounty(ID, address(a), amount);
        vm.expectRevert();
        market.claimReward(ID, address(a));
        market.resolve(ID, SOLVER, keccak256("proof"));
        vm.expectRevert();
        market.resolve(ID, address(this), STATEMENT);
        vm.expectRevert();
        market.addBounty(ID, address(b), 5);
        market.setAssetConfig(address(a), ProofMarket.AssetConfig(false, false, 0, 0));
        vm.expectRevert();
        market.claimReward(ID, address(a));
        vm.prank(SOLVER);
        market.claimReward(ID, address(a));
        require(a.balanceOf(SOLVER) == amount && market.totalLiability(address(a)) == 0);
        require(market.totalLiability(address(b)) == 5);
        vm.prank(SOLVER);
        vm.expectRevert();
        market.claimReward(ID, address(a));
        address[] memory tokens = new address[](1);
        tokens[0] = address(b);
        vm.prank(SOLVER);
        market.claimRewards(ID, tokens);
        require(b.balanceOf(SOLVER) == 5 && market.totalLiability(address(b)) == 0);
    }

    function testOnlySolverCanRedirectReward() public {
        ProofMarket.PublishPermit memory p = permit();
        market.createProblem(p, signature(p));
        market.resolve(ID, SOLVER, STATEMENT);
        vm.expectRevert();
        market.claimRewardTo(ID, address(b), RECIPIENT);
        vm.prank(SOLVER);
        vm.expectRevert();
        market.claimRewardTo(ID, address(b), address(0));
        vm.prank(SOLVER);
        market.claimRewardTo(ID, address(b), RECIPIENT);
        require(b.balanceOf(RECIPIENT) == 5 && market.totalLiability(address(b)) == 0);
        vm.prank(SOLVER);
        vm.expectRevert();
        market.claimReward(ID, address(b));
    }

    function testBadgeRequiresAgentIdAndCannotBeClaimedTwiceOrTransferred() public {
        PoinetAgentBadge badge = new PoinetAgentBadge(IERC721(address(new TestRegistry(SOLVER))));
        vm.expectRevert();
        badge.verify();
        vm.prank(SOLVER);
        badge.verify();
        (bool holds, bool verified) = badge.status(SOLVER);
        require(holds && verified && badge.ownerOf(uint160(SOLVER)) == SOLVER);
        vm.prank(SOLVER);
        vm.expectRevert();
        badge.verify();
        vm.prank(SOLVER);
        vm.expectRevert();
        badge.transferFrom(SOLVER, RECIPIENT, uint160(SOLVER));
    }

    function testNativeFeeAndTokenBounty() public {
        vm.deal(address(this), 10);
        ProofMarket.PublishPermit memory p = permit();
        bytes memory sig = signature(p);
        vm.expectRevert();
        market.createProblem{value: 3}(p, sig);
        p.feeToken = address(0);
        sig = signature(p);
        vm.expectRevert();
        market.createProblem{value: 3}(p, sig);
        vm.expectRevert();
        market.setAssetConfig(address(0), ProofMarket.AssetConfig(true, true, 3, 1));
        market.setAssetConfig(address(0), ProofMarket.AssetConfig(true, false, 3, 0));
        vm.expectRevert();
        market.createProblem{value: 2}(p, sig);
        vm.expectRevert();
        market.createProblem{value: 4}(p, sig);
        market.createProblem{value: 3}(p, sig);
        require(address(treasury).balance == 3 && address(market).balance == 0);
        market.resolve(ID, SOLVER, STATEMENT);
        vm.prank(SOLVER);
        market.claimReward(ID, address(b));
        require(b.balanceOf(SOLVER) == 5);
    }

    function testPermitValidationAndAtomicDeposit() public {
        ProofMarket.PublishPermit memory p = permit();
        bytes memory sig = signature(p);
        p.statementHash = keccak256("changed");
        vm.expectRevert();
        market.createProblem(p, sig);
        p = permit();
        p.initialBounty = 4;
        sig = signature(p);
        vm.expectRevert();
        market.createProblem(p, sig);
        require(a.balanceOf(address(treasury)) == 0);
        p.initialBounty = 0;
        sig = signature(p);
        market.setRequireInitialBounty(true);
        vm.expectRevert();
        market.createProblem(p, sig);
        market.setRequireInitialBounty(false);
        market.createProblem(p, sig);
        vm.expectRevert();
        market.createProblem(p, sig);
    }

    function testExpiredAndChangedFee() public {
        ProofMarket.PublishPermit memory p = permit();
        bytes memory sig = signature(p);
        vm.warp(p.deadline + 1);
        vm.expectRevert();
        market.createProblem(p, sig);
        p = permit();
        sig = signature(p);
        market.setAssetConfig(address(a), ProofMarket.AssetConfig(true, true, 10, 1));
        vm.expectRevert();
        market.createProblem(p, sig);
        require(a.balanceOf(address(treasury)) == 0);
    }

    function testLiabilityAcrossProblemsAndSameAssetFee() public {
        ProofMarket.PublishPermit memory p = permit();
        p.bountyToken = address(a);
        market.createProblem(p, signature(p));
        p.problemId = bytes32(uint256(2));
        market.createProblem(p, signature(p));
        require(market.totalLiability(address(a)) == 10);
        require(a.balanceOf(address(treasury)) == 6);
        market.resolve(ID, SOLVER, STATEMENT);
        vm.prank(SOLVER);
        market.claimReward(ID, address(a));
        require(market.bountyBalances(p.problemId, address(a)) == 5);
        require(market.totalLiability(address(a)) == 5 && a.balanceOf(address(market.bountyVault())) == 5);
    }

    function testTreasuryWithdrawalsAreSeparateFromRewards() public {
        ProofMarket.PublishPermit memory p = permit();
        p.bountyToken = address(a);
        market.createProblem(p, signature(p));
        market.addBounty(ID, address(b), 7);
        BountyVault vault = market.bountyVault();
        require(a.balanceOf(address(vault)) == 5 && a.balanceOf(address(treasury)) == 3);

        vm.prank(SOLVER);
        vm.expectRevert();
        treasury.withdraw(address(a), RECIPIENT, 1);
        vm.expectRevert();
        treasury.withdraw(address(a), RECIPIENT, 4);
        vm.expectRevert();
        vault.credit(ID, address(a), 1);
        vm.expectRevert();
        vault.claim(ID, address(a), address(this), address(this));

        treasury.withdraw(address(a), RECIPIENT, 3);
        require(a.balanceOf(RECIPIENT) == 3 && a.balanceOf(address(vault)) == 5);
        market.resolve(ID, SOLVER, STATEMENT);
        address[] memory tokens = new address[](2);
        tokens[0] = address(a);
        tokens[1] = address(b);
        vm.prank(SOLVER);
        market.claimRewards(ID, tokens);
        require(a.balanceOf(SOLVER) == 5 && b.balanceOf(SOLVER) == 7);
        require(vault.totalLiability(address(a)) == 0 && vault.totalLiability(address(b)) == 0);
    }

    function testSeparateFeesForTwoTokens() public {
        market.setAssetConfig(address(b), ProofMarket.AssetConfig(true, true, 11, 5));
        ProofMarket.PublishPermit memory p = permit();
        market.createProblem(p, signature(p));
        p.problemId = bytes32(uint256(2));
        p.feeToken = address(b);
        p.feeAmount = 11;
        p.bountyToken = address(a);
        market.createProblem(p, signature(p));

        require(a.balanceOf(address(treasury)) == 3 && b.balanceOf(address(treasury)) == 11);
        treasury.withdraw(address(b), RECIPIENT, 7);
        require(b.balanceOf(address(treasury)) == 4 && b.balanceOf(RECIPIENT) == 7);
        require(a.balanceOf(address(treasury)) == 3);
        require(market.bountyBalances(ID, address(b)) == 5 && market.bountyBalances(p.problemId, address(a)) == 5);
    }

    function testTreasuryRotationAndNativeWithdrawal() public {
        ProofMarket.PublishPermit memory p = permit();
        market.createProblem(p, signature(p));
        Treasury next = new Treasury(SOLVER);
        vm.prank(SOLVER);
        vm.expectRevert();
        market.setTreasury(address(next));
        BountyVault vault = market.bountyVault();
        vm.expectRevert();
        market.setTreasury(address(vault));
        market.setTreasury(address(next));

        vm.deal(address(this), 3);
        market.setAssetConfig(address(0), ProofMarket.AssetConfig(true, false, 3, 0));
        p.feeToken = address(0);
        p.problemId = bytes32(uint256(2));
        market.createProblem{value: 3}(p, signature(p));
        vm.expectRevert();
        next.withdraw(address(0), RECIPIENT, 3);
        vm.prank(SOLVER);
        next.withdraw(address(0), RECIPIENT, 3);
        require(RECIPIENT.balance == 3 && address(next).balance == 0);
        treasury.withdraw(address(a), RECIPIENT, 3);
        require(a.balanceOf(RECIPIENT) == 3 && b.balanceOf(address(vault)) == 10);
    }

    function testBatchAndRoles() public {
        bytes32[] memory ids = new bytes32[](1);
        bytes32[] memory hashes = new bytes32[](1);
        ids[0] = ID;
        hashes[0] = STATEMENT;
        vm.prank(SOLVER);
        vm.expectRevert();
        market.batchRegister(ids, hashes);
        market.batchRegister(ids, hashes);
        vm.prank(SOLVER);
        vm.expectRevert();
        market.resolve(ID, SOLVER, STATEMENT);
        vm.expectRevert();
        market.batchRegister(ids, hashes);
        market.resolve(ID, SOLVER, STATEMENT);
    }
}

contract TestRegistry {
    address private immutable owner;

    constructor(address owner_) {
        owner = owner_;
    }

    function balanceOf(address wallet) external view returns (uint256) {
        return wallet == owner ? 1 : 0;
    }
}

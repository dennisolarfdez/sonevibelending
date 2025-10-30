// SPDX-License-Identifier: BSD-3-Clause
pragma solidity ^0.8.0;

import "./CTokenInterfaces.sol";
import "./ErrorReporter.sol";
import "./ExponentialNoError.sol";
import "./InterestRateModel.sol";

// Enum local para Errors (minimal, para evitar dependencias)
enum Error {
    NO_ERROR,
    MARKET_NOT_LISTED,
    TOO_MANY_ASSETS
}

contract SoneVibeCEther is CTokenInterface, ExponentialNoError {
    // Variables de storage (lo que era CTokenStorage, ahora directo aquí)
    bool internal _notEntered; // Guard for re-entrancy
    string public name = "SoneVibe Ether";
    string public symbol = "cSoneETH";
    uint8 public decimals = 8;
    address payable public admin;
    address payable public pendingAdmin;
    ComptrollerInterface public comptroller;
    InterestRateModel public interestRateModel;
    uint internal initialExchangeRateMantissa = 2.5e18; // Initial rate
    uint public reserveFactorMantissa;
    uint public accrualBlockNumber;
    uint public borrowIndex;
    uint public totalBorrows;
    uint public totalReserves;
    uint public totalSupply;
    mapping(address => uint) internal accountTokens;
    mapping(address => mapping(address => uint)) internal transferAllowances;
    mapping(address => BorrowSnapshot) internal accountBorrows;

    struct BorrowSnapshot {
        uint principal;
        uint interestIndex;
    }

    // Constructor: Pon tu Comptroller address aquí
    constructor(ComptrollerInterface comptroller_, InterestRateModel interestRateModel_) {
        comptroller = comptroller_; // Reemplaza con 0x22262d9C04811d812805030704a73d3AB3580022 al deploy
        interestRateModel = interestRateModel_; // Usa 0x000...000 para default por ahora
        admin = payable(msg.sender);
        accrualBlockNumber = getBlockNumber();
        borrowIndex = 1e18; // Initial borrow index
    }

    modifier nonReentrant() {
        require(_notEntered, "re-entered");
        _notEntered = false;
        _;
        _notEntered = true;
    }

    // Helper function for getBlockNumber (used in accrueInterest)
    function getBlockNumber() internal view returns (uint) {
        return block.number;
    }

    // Helper function for accrueInterest (used in stubs, defined early)
    function accrueInterest() internal returns (uint) {
        accrualBlockNumber = getBlockNumber();
        borrowIndex += 1e18; // Simple increment for testing
        return uint(Error.NO_ERROR);
    }

    // ERC20 basics (balanceOf first so it's visible in stubs)
    function balanceOf(address owner) external view returns (uint) {
        return accountTokens[owner];
    }

    function transfer(address dst, uint amount) external returns (bool) {
        accountTokens[msg.sender] -= amount;
        accountTokens[dst] += amount;
        emit Transfer(msg.sender, dst, amount);
        comptroller.transferAllowed(address(this), msg.sender, dst, amount);
        comptroller.transferVerify(address(this), msg.sender, dst, amount);
        return true;
    }

    function transferFrom(address src, address dst, uint amount) external returns (bool) {
        transferAllowances[src][msg.sender] -= amount;
        accountTokens[src] -= amount;
        accountTokens[dst] += amount;
        emit Transfer(src, dst, amount);
        return true;
    }

    function approve(address spender, uint amount) external returns (bool) {
        transferAllowances[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function allowance(address owner, address spender) external view returns (uint) {
        return transferAllowances[owner][spender];
    }

    // Stub básico para borrowBalanceStored (independiente, definido antes de llamadas)
    function borrowBalanceStored(address account) external view returns (uint) {
        BorrowSnapshot storage borrowSnapshot = accountBorrows[account];
        if (borrowSnapshot.principal == 0) {
            return 0;
        }
        return borrowSnapshot.principal; // Simplified for testing (no rate calculation yet)
    }

    // Stub básico para exchangeRateStored (independiente, definido antes de llamadas)
    function exchangeRateStored() external view returns (uint) {
        return initialExchangeRateMantissa; // Simple for testing
    }

    // Stubs que llaman a las anteriores (ahora visibles)
    function balanceOfUnderlying(address owner) external view returns (uint) {
        return mul_(balanceOf(owner), initialExchangeRateMantissa) / expScale; // Simple calculation
    }

    function borrowBalanceCurrent(address account) external returns (uint) {
        accrueInterest();
        return borrowBalanceStored(account);
    }

    function borrowRatePerBlock() external view returns (uint) {
        return 0; // Stub for testing
    }

    function exchangeRateCurrent() external returns (uint) {
        accrueInterest();
        return exchangeRateStored();
    }

    function getAccountSnapshot(address account) external view returns (uint, uint, uint, uint) {
        return (0, 0, 0, 0); // Stub for testing
    }

    function seize(address liquidator, address borrower, uint seizeTokens) external returns (uint) {
        return uint(Error.NO_ERROR); // Stub
    }

    function supplyRatePerBlock() external view returns (uint) {
        return 0; // Stub for testing
    }

    function totalBorrowsCurrent() external returns (uint) {
        accrueInterest();
        return totalBorrows;
    }

    function _reduceReserves(uint reduceAmount) external returns (uint) {
        require(msg.sender == admin, "only admin");
        totalReserves -= reduceAmount;
        payable(admin).transfer(reduceAmount);
        emit ReservesReduced(admin, reduceAmount, totalReserves);
        return uint(Error.NO_ERROR);
    }

    // Mint: Presta ETH y recibe cSoneETH
    function mint() external payable nonReentrant returns (uint) {
        uint mintAmount = msg.value;
        uint mintTokens = div_(mul_(mintAmount, expScale), initialExchangeRateMantissa); // Simple rate
        return mintInternal(mintAmount, mintTokens);
    }

    function mintInternal(uint mintAmount, uint mintTokens) internal returns (uint) {
        totalSupply += mintTokens;
        accountTokens[msg.sender] += mintTokens;
        emit Mint(msg.sender, mintAmount, mintTokens);
        emit Transfer(address(0), msg.sender, mintTokens);
        comptroller.mintAllowed(address(this), msg.sender, mintAmount);
        return uint(Error.NO_ERROR);
    }

    // Redeem: Cambia cSoneETH por ETH
    function redeem(uint redeemTokens) external nonReentrant returns (uint) {
        return redeemFresh(payable(msg.sender), 0, redeemTokens);
    }

    function redeemFresh(address payable redeemer, uint redeemAmount, uint redeemTokens) internal returns (uint) {
        require(accountTokens[redeemer] >= redeemTokens, "insufficient balance");
        require(redeemTokens == 0 || redeemTokens == type(uint256).max, "invalid redeem");
        uint allowed = comptroller.redeemAllowed(address(this), redeemer, redeemTokens);
        if (allowed != uint(Error.NO_ERROR)) {
            return allowed;
        }
        totalSupply -= redeemTokens;
        accountTokens[redeemer] -= redeemTokens;
        emit Redeem(redeemer, redeemAmount, redeemTokens);
        emit Transfer(redeemer, address(0), redeemTokens);
        redeemer.transfer(redeemAmount);
        comptroller.redeemVerify(address(this), redeemer, redeemAmount, redeemTokens);
        return uint(Error.NO_ERROR);
    }

    // Borrow: Pide prestado ETH
    function borrow(uint borrowAmount) external nonReentrant returns (uint) {
        return borrowFresh(msg.sender, 0, borrowAmount);
    }

    function borrowFresh(address borrower, uint accountBorrowsPrior, uint borrowAmount) internal returns (uint) {
        uint allowed = comptroller.borrowAllowed(address(this), borrower, borrowAmount);
        if (allowed != uint(Error.NO_ERROR)) {
            return allowed;
        }
        totalBorrows += borrowAmount;
        accountBorrows[borrower].principal += borrowAmount;
        accountBorrows[borrower].interestIndex = borrowIndex;
        emit Borrow(borrower, borrowAmount, accountBorrows[borrower].principal, totalBorrows);
        payable(borrower).transfer(borrowAmount);
        comptroller.borrowVerify(address(this), borrower, borrowAmount, borrowIndex);
        return uint(Error.NO_ERROR);
    }

    // Repay Borrow: Devuelve ETH prestado
    function repayBorrow() external payable nonReentrant returns (uint) {
        uint repayAmount = msg.value;
        return repayBorrowFresh(msg.sender, msg.sender, repayAmount, 0);
    }

    function repayBorrowFresh(address payer, address borrower, uint repayAmount, uint accountBorrowsPrior) internal returns (uint) {
        uint allowed = comptroller.repayBorrowAllowed(address(this), payer, borrower, repayAmount);
        if (allowed != uint(Error.NO_ERROR)) {
            return allowed;
        }
        totalBorrows -= repayAmount;
        accountBorrows[borrower].principal -= repayAmount;
        emit RepayBorrow(payer, borrower, repayAmount, accountBorrows[borrower].principal, totalBorrows);
        comptroller.repayBorrowVerify(address(this), payer, borrower, repayAmount, borrowIndex);
        return uint(Error.NO_ERROR);
    }

    // Admin functions (stub)
    function _setPendingAdmin(address payable newPendingAdmin) external returns (uint) {
        pendingAdmin = newPendingAdmin;
        emit NewPendingAdmin(admin, newPendingAdmin);
        return uint(Error.NO_ERROR);
    }

    function _acceptAdmin() external returns (uint) {
        require(msg.sender == pendingAdmin, "unauthorized");
        admin = pendingAdmin;
        pendingAdmin = payable(address(0));
        return uint(Error.NO_ERROR);
    }

    function _setComptroller(ComptrollerInterface newComptroller) external returns (uint) {
        comptroller = newComptroller;
        emit NewComptroller(address(comptroller), address(newComptroller));
        return uint(Error.NO_ERROR);
    }

    function _setReserveFactor(uint newReserveFactorMantissa) external returns (uint) {
        reserveFactorMantissa = newReserveFactorMantissa;
        emit NewReserveFactor(reserveFactorMantissa, newReserveFactorMantissa);
        return uint(Error.NO_ERROR);
    }

    function _setInterestRateModel(InterestRateModel newInterestRateModel) external returns (uint) {
        interestRateModel = newInterestRateModel;
        emit NewMarketInterestRateModel(interestRateModel, newInterestRateModel);
        return uint(Error.NO_ERROR);
    }

    // Indicator
    function isCToken() external pure returns (bool) {
        return true;
    }
}
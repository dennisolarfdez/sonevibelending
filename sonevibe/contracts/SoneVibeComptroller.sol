// SPDX-License-Identifier: BSD-3-Clause
pragma solidity ^0.8.0;

import "./CTokenInterfaces.sol";
import "./ErrorReporter.sol";
import "./ExponentialNoError.sol";

// Placeholder interface for PriceOracle – define aquí, fuera del contrato
interface PriceOracle {
    function getUnderlyingPrice(CTokenInterface cToken) external view returns (uint);
}

contract SoneVibeComptroller is ComptrollerInterface, ComptrollerErrorReporter, ExponentialNoError {
    /// @notice Emitted when an admin supports a market
    event MarketListed(CTokenInterface cToken);

    /// @notice Emitted when a request to enter market is validated
    event MarketEntered(CTokenInterface cToken, address account);

    /// @notice Emitted when close factor is changed by admin
    event NewCloseFactor(uint oldCloseFactorMantissa, uint newCloseFactorMantissa);

    /// @notice Emitted when a collateral factor is changed by admin
    event NewCollateralFactor(CTokenInterface cToken, uint oldCollateralFactorMantissa, uint newCollateralFactorMantissa);

    /// @notice Emitted when liquidation incentive is changed by admin
    event NewLiquidationIncentive(uint oldLiquidationIncentiveMantissa, uint newLiquidationIncentiveMantissa);

    // closeFactorMantissa must be strictly greater than this value
    uint internal constant CLOSE_FACTOR_MIN_MANTISSA = 0.05e18; // 0.05
    // closeFactorMantissa must not exceed this value
    uint internal constant CLOSE_FACTOR_MAX_MANTISSA = 0.9e18; // 0.9
    // No collateralFactorMantissa may exceed this value
    uint internal constant COLLATERAL_FACTOR_MAX_MANTISSA = 0.9e18; // 0.9

    address public admin;
    CTokenInterface[] public allMarkets;

    mapping(address => bool) public isDeprecated;
    mapping(address => Market) public markets;

    struct Market {
        bool isListed;
        uint collateralFactorMantissa;
    }

    // Mapeo separado para membership (no en struct, para evitar errores)
    mapping(address => mapping(address => bool)) public accountMembership;

    mapping(address => address[]) public accountAssets;

    uint public constant maxAssets = 10; // max number of assets a user can enter

    uint public closeFactorMantissa;
    uint public liquidationIncentiveMantissa;
    PriceOracle public oracle;

    address public pendingAdminAddress;

    constructor() {
        admin = msg.sender;
        closeFactorMantissa = 0.2e18; // 0.2
        liquidationIncentiveMantissa = 1.08e18; // 1.08
    }

    modifier onlyAdmin() {
        require(msg.sender == admin, "only admin can call this");
        _;
    }

    // Implementación requerida: isComptroller
    function isComptroller() external pure override returns (bool) {
        return true;
    }

    /*** Assets You Are In ***/

    function enterMarkets(address[] calldata cTokens) external override returns (uint[] memory) {
        uint len = cTokens.length;
        uint[] memory results = new uint[](len);
        for (uint i = 0; i < len; i++) {
            CTokenInterface cToken = CTokenInterface(cTokens[i]);
            results[i] = uint(addToMarketInternal(cToken, msg.sender));
        }
        return results;
    }

    function exitMarket(address cTokenAddress) external override returns (uint) {
        Market storage marketToExit = markets[cTokenAddress];
        if (!accountMembership[cTokenAddress][msg.sender]) {
            return uint(Error.NO_ERROR);
        }
        // Simple exit: remove from list (básico, sin checks full)
        accountMembership[cTokenAddress][msg.sender] = false;
        // Remove from accountAssets (simplificado)
        return uint(Error.NO_ERROR);
    }

    function addToMarketInternal(CTokenInterface cToken, address borrower) internal returns (Error) {
        Market storage marketToJoin = markets[address(cToken)];
        if (!marketToJoin.isListed) {
            return Error.MARKET_NOT_LISTED;
        }
        if (accountMembership[address(cToken)][borrower] == true) {
            return Error.NO_ERROR;
        }
        if (accountAssets[borrower].length >= maxAssets) {
            return Error.TOO_MANY_ASSETS;
        }
        accountMembership[address(cToken)][borrower] = true;
        accountAssets[borrower].push(address(cToken));
        emit MarketEntered(cToken, borrower);
        return Error.NO_ERROR;
    }

    // Función básica para listar un market (admin only)
    function _supportMarket(CTokenInterface cToken) external onlyAdmin {
        address cTokenAddr = address(cToken);
        if (markets[cTokenAddr].isListed) {
            return;
        }
        markets[cTokenAddr] = Market({isListed: true, collateralFactorMantissa: 0}); // Ahora sin mapping, OK
        allMarkets.push(cToken);
        emit MarketListed(cToken);
    }

    // Implementación requerida: getAccountLiquidity (básico, retorna 0 por ahora)
    function getAccountLiquidity(address account) external view override returns (uint, uint, uint) {
        return (0, 0, 0); // Liquidez 0 para testing; expande después
    }

    // Implementación requerida: getHypotheticalAccountLiquidity (básico)
    function getHypotheticalAccountLiquidity(
        address account,
        address cTokenModify,
        uint redeemTokens,
        uint borrowAmount
    ) external view override returns (uint, uint, uint) {
        return (0, 0, 0); // Similar, 0 para testing
    }

    /*** Policy Hooks ***/

    function mintAllowed(address cToken, address minter, uint mintAmount) external override returns (uint) {
        if (!markets[cToken].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function mintVerify(address cToken, address minter, uint actualMintAmount, uint mintTokens) external override {
        // No-op for now
    }

    function redeemAllowed(address cToken, address redeemer, uint redeemTokens) external override returns (uint) {
        if (!markets[cToken].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function redeemVerify(address cToken, address redeemer, uint redeemAmount, uint redeemTokens) external override {
        // No-op for now
    }

    function borrowAllowed(address cToken, address borrower, uint borrowAmount) external override returns (uint) {
        if (!markets[cToken].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        if (!accountMembership[cToken][borrower]) {
            Error err = addToMarketInternal(CTokenInterface(cToken), borrower);
            if (err != Error.NO_ERROR) {
                return uint(err);
            }
        }
        return uint(Error.NO_ERROR);
    }

    function borrowVerify(address cToken, address borrower, uint actualAmount, uint borrowIndex) external override {
        // No-op for now
    }

    function repayBorrowAllowed(address cToken, address payer, address borrower, uint repayAmount) external override returns (uint) {
        if (!markets[cToken].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function repayBorrowVerify(address cToken, address payer, address borrower, uint actualRepayAmount, uint borrowerIndex) external override {
        // No-op for now
    }

    function liquidateBorrowAllowed(address cTokenBorrowed, address cTokenCollateral, address liquidator, address borrower, uint repayAmount) external override returns (uint) {
        if (!markets[cTokenBorrowed].isListed || !markets[cTokenCollateral].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function liquidateBorrowVerify(address cTokenBorrowed, address cTokenCollateral, address liquidator, address borrower, uint actualRepayAmount, uint seizeTokens) external override {
        // No-op for now
    }

    function seizeAllowed(address cTokenCollateral, address cTokenBorrowed, address liquidator, address borrower, uint seizeTokens) external override returns (uint) {
        if (!markets[cTokenCollateral].isListed || !markets[cTokenBorrowed].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function seizeVerify(address cTokenCollateral, address cTokenBorrowed, address liquidator, address borrower, uint seizeTokens) external override {
        // No-op for now
    }

    function transferAllowed(address cToken, address src, address dst, uint transferTokens) external override returns (uint) {
        if (!markets[cToken].isListed) {
            return uint(Error.MARKET_NOT_LISTED);
        }
        return uint(Error.NO_ERROR);
    }

    function transferVerify(address cToken, address src, address dst, uint transferTokens) external override {
        // No-op for now
    }

    /*** Liquidity/Liquidation Calculations ***/

    function liquidateCalculateSeizeTokens(address cTokenBorrowed, address cTokenCollateral, uint actualRepayAmount) external view override returns (uint, uint) {
        // Simple calculation for now: seize 5% of repay
        uint seizeTokens = mul_(actualRepayAmount, 0.05e18);
        return (seizeTokens, seizeTokens);
    }

    function getAllMarkets() external view returns (CTokenInterface[] memory) {
        return allMarkets;
    }
    address public vibeAddress; // Para VIBE

function _setVibeAddress(address newVibeAddress) external onlyAdmin {
    vibeAddress = newVibeAddress;
}
}
// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IERC20} from "../interfaces/IERC20.sol";
import {IKronSwapCallee} from "../interfaces/IKronSwapCallee.sol";
import {IKronSwapFactory} from "../interfaces/IKronSwapFactory.sol";
import {IKronSwapPair} from "../interfaces/IKronSwapPair.sol";
import {Math} from "../libraries/Math.sol";
import {TransferHelper} from "../libraries/TransferHelper.sol";
import {UQ112x112} from "../libraries/UQ112x112.sol";
import {KronSwapERC20} from "./KronSwapERC20.sol";

/// @title KronSwap Constant-Product Pool
/// @notice Full-range x*y=k liquidity pool with 0.30% fee, optional 1/6 protocol share, and TWAP accumulators.
contract KronSwapPair is KronSwapERC20, IKronSwapPair {
    using UQ112x112 for uint224;

    error ReentrantCall();
    error OnlyFactory();
    error ReserveOverflow();
    error InsufficientLiquidityMinted();
    error InsufficientLiquidityBurned();
    error InsufficientOutputAmount();
    error InsufficientLiquidity();
    error InvalidRecipient();
    error InsufficientInputAmount();
    error KInvariantFailed();

    uint256 public constant override MINIMUM_LIQUIDITY = 1000;

    address public immutable override factory;
    address public override token0;
    address public override token1;

    uint112 private _reserve0;
    uint112 private _reserve1;
    uint32 private _blockTimestampLast;

    uint256 public override price0CumulativeLast;
    uint256 public override price1CumulativeLast;
    uint256 public override kLast;

    uint256 private _unlocked = 1;

    modifier nonReentrant() {
        if (_unlocked == 0) revert ReentrantCall();
        _unlocked = 0;
        _;
        _unlocked = 1;
    }

    constructor() {
        factory = msg.sender;
    }

    function initialize(address token0_, address token1_) external override {
        if (msg.sender != factory) revert OnlyFactory();
        token0 = token0_;
        token1 = token1_;
    }

    function getReserves()
        public
        view
        override
        returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast)
    {
        reserve0 = _reserve0;
        reserve1 = _reserve1;
        blockTimestampLast = _blockTimestampLast;
    }

    function mint(address to) external override nonReentrant returns (uint256 liquidity) {
        (uint112 res0, uint112 res1,) = getReserves();
        uint256 bal0 = IERC20(token0).balanceOf(address(this));
        uint256 bal1 = IERC20(token1).balanceOf(address(this));
        uint256 in0 = bal0 - res0;
        uint256 in1 = bal1 - res1;

        bool feeActive = _settleProtocolFee(res0, res1);
        uint256 supply = totalSupply;

        if (supply == 0) {
            uint256 root = Math.sqrt(in0 * in1);
            if (root <= MINIMUM_LIQUIDITY) revert InsufficientLiquidityMinted();
            liquidity = root - MINIMUM_LIQUIDITY;
            _mint(address(0), MINIMUM_LIQUIDITY);
        } else {
            liquidity = Math.min((in0 * supply) / res0, (in1 * supply) / res1);
            if (liquidity == 0) revert InsufficientLiquidityMinted();
        }

        _mint(to, liquidity);
        _writeReserves(bal0, bal1, res0, res1);
        if (feeActive) kLast = uint256(_reserve0) * uint256(_reserve1);

        emit Mint(msg.sender, in0, in1);
    }

    function burn(address to) external override nonReentrant returns (uint256 amount0, uint256 amount1) {
        (uint112 res0, uint112 res1,) = getReserves();
        address t0 = token0;
        address t1 = token1;
        uint256 bal0 = IERC20(t0).balanceOf(address(this));
        uint256 bal1 = IERC20(t1).balanceOf(address(this));
        uint256 lpBalance = balanceOf[address(this)];

        bool feeActive = _settleProtocolFee(res0, res1);
        uint256 supply = totalSupply;
        amount0 = (lpBalance * bal0) / supply;
        amount1 = (lpBalance * bal1) / supply;
        if (amount0 == 0 || amount1 == 0) revert InsufficientLiquidityBurned();

        _burn(address(this), lpBalance);
        TransferHelper.safeTransfer(t0, to, amount0);
        TransferHelper.safeTransfer(t1, to, amount1);

        bal0 = IERC20(t0).balanceOf(address(this));
        bal1 = IERC20(t1).balanceOf(address(this));

        _writeReserves(bal0, bal1, res0, res1);
        if (feeActive) kLast = uint256(_reserve0) * uint256(_reserve1);

        emit Burn(msg.sender, amount0, amount1, to);
    }

    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data)
        external
        override
        nonReentrant
    {
        if (amount0Out == 0 && amount1Out == 0) revert InsufficientOutputAmount();
        (uint112 res0, uint112 res1,) = getReserves();
        if (amount0Out >= res0 || amount1Out >= res1) revert InsufficientLiquidity();

        uint256 bal0;
        uint256 bal1;
        {
            address t0 = token0;
            address t1 = token1;
            if (to == t0 || to == t1) revert InvalidRecipient();

            if (amount0Out > 0) TransferHelper.safeTransfer(t0, to, amount0Out);
            if (amount1Out > 0) TransferHelper.safeTransfer(t1, to, amount1Out);
            if (data.length > 0) IKronSwapCallee(to).uniswapV2Call(msg.sender, amount0Out, amount1Out, data);

            bal0 = IERC20(t0).balanceOf(address(this));
            bal1 = IERC20(t1).balanceOf(address(this));
        }

        uint256 in0 = bal0 > res0 - amount0Out ? bal0 - (res0 - amount0Out) : 0;
        uint256 in1 = bal1 > res1 - amount1Out ? bal1 - (res1 - amount1Out) : 0;
        if (in0 == 0 && in1 == 0) revert InsufficientInputAmount();

        {
            uint256 adj0 = (bal0 * 1000) - (in0 * 3);
            uint256 adj1 = (bal1 * 1000) - (in1 * 3);
            if (adj0 * adj1 < uint256(res0) * uint256(res1) * 1_000_000) revert KInvariantFailed();
        }

        _writeReserves(bal0, bal1, res0, res1);
        emit Swap(msg.sender, in0, in1, amount0Out, amount1Out, to);
    }

    function skim(address to) external override nonReentrant {
        address t0 = token0;
        address t1 = token1;
        TransferHelper.safeTransfer(t0, to, IERC20(t0).balanceOf(address(this)) - _reserve0);
        TransferHelper.safeTransfer(t1, to, IERC20(t1).balanceOf(address(this)) - _reserve1);
    }

    function sync() external override nonReentrant {
        _writeReserves(IERC20(token0).balanceOf(address(this)), IERC20(token1).balanceOf(address(this)), _reserve0, _reserve1);
    }

    function _writeReserves(uint256 bal0, uint256 bal1, uint112 prevRes0, uint112 prevRes1) private {
        if (bal0 > type(uint112).max || bal1 > type(uint112).max) revert ReserveOverflow();

        uint32 nowTs = uint32(block.timestamp % 2 ** 32);
        uint32 elapsed;
        unchecked {
            // Intentional modulo-2^32 wrap for TWAP timestamp deltas.
            elapsed = nowTs - _blockTimestampLast;
        }
        if (elapsed > 0 && prevRes0 != 0 && prevRes1 != 0) {
            unchecked {
                // Intentional uint256 wrap for TWAP cumulative price accumulators.
                price0CumulativeLast += uint256(UQ112x112.encode(prevRes1).uqdiv(prevRes0)) * elapsed;
                price1CumulativeLast += uint256(UQ112x112.encode(prevRes0).uqdiv(prevRes1)) * elapsed;
            }
        }

        // forge-lint: disable-next-line(unsafe-typecast)
        _reserve0 = uint112(bal0);
        // forge-lint: disable-next-line(unsafe-typecast)
        _reserve1 = uint112(bal1);
        _blockTimestampLast = nowTs;
        emit Sync(_reserve0, _reserve1);
    }

    function _settleProtocolFee(uint112 res0, uint112 res1) private returns (bool feeActive) {
        address recipient = IKronSwapFactory(factory).feeTo();
        feeActive = recipient != address(0);
        uint256 prevK = kLast;

        if (feeActive) {
            if (prevK != 0) {
                uint256 rootK = Math.sqrt(uint256(res0) * uint256(res1));
                uint256 rootPrevK = Math.sqrt(prevK);
                if (rootK > rootPrevK) {
                    uint256 numerator = totalSupply * (rootK - rootPrevK);
                    uint256 denominator = (rootK * 5) + rootPrevK;
                    uint256 protocolLp = numerator / denominator;
                    if (protocolLp > 0) _mint(recipient, protocolLp);
                }
            }
        } else if (prevK != 0) {
            kLast = 0;
        }
    }
}

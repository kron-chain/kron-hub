import { parseAbi } from 'viem';

// Human-readable ABI subset used by backend; every item is verified against deployments/abis/*.json in test/abi-sync.test.ts.
export const kronUsdtAbi = parseAbi([
  'function minterMinted(address minter) view returns (uint256)',
  'function totalSupply() view returns (uint256)',
  'function balanceOf(address owner) view returns (uint256)',
  'function setMinter(address minter, bool active, bool canBurnFrom, uint256 cap)',
  'function mint(address to, uint256 amount)',
  'error Forbidden()',
  'error MinterCapExceeded(address minter, uint256 nextMinted, uint256 cap)',
  'error ExceedsMinterMinted(address minter, uint256 burnAmount, uint256 minted)',
]);

export const kronBridgeVaultAbi = parseAbi([
  'function minDepositAmount() view returns (uint256)',
  'function withdrawFee() view returns (uint256)',
  'function maxSingleAmount() view returns (uint256)',
  'function dailyLimit() view returns (uint256)',
  'function remainingDailyLimit() view returns (uint256)',
  'function lockedPrincipal() view returns (uint256)',
  'function collectedFees() view returns (uint256)',
  'function paused() view returns (bool)',
  'function processedBurns(uint256 burnNonce) view returns (bool)',
  'function deposit(uint256 amount, address recipient) returns (uint256 nonce, uint256 receivedAmount)',
  'function release(bytes32 burnTxHash, uint256 burnNonce, address recipient, uint256 grossAmount, bytes[] signatures)',
  'function pause()',
  'event Deposited(uint256 indexed nonce, address indexed sender, address indexed recipient, uint256 amount)',
  'event Released(uint256 indexed burnNonce, bytes32 indexed burnTxHash, address indexed recipient, uint256 netAmount, uint256 fee)',
  'error AlreadyProcessed(uint256 sourceNonce)',
  'error BridgePaused()',
  'error SingleLimitExceeded(uint256 amount, uint256 limit)',
  'error DailyLimitExceeded(uint256 requested, uint256 available)',
  'error InvalidSignatureCount()',
  'error InvalidSignature()',
  'error UnsortedOrDuplicateSigner()',
  'error PrincipalInvariantViolation()',
]);

export const kronBridgeAbi = parseAbi([
  'function minBurnAmount() view returns (uint256)',
  'function gasDropAmount() view returns (uint256)',
  'function minGasDropDeposit() view returns (uint256)',
  'function maxSingleAmount() view returns (uint256)',
  'function dailyLimit() view returns (uint256)',
  'function remainingDailyLimit() view returns (uint256)',
  'function paused() view returns (bool)',
  'function processedDeposits(uint256 depositNonce) view returns (bool)',
  'function mint(bytes32 depositTxHash, uint256 depositNonce, address recipient, uint256 amount, bytes[] signatures)',
  'function burn(uint256 amount, address bscRecipient) returns (uint256 nonce)',
  'function pause()',
  'event Minted(uint256 indexed depositNonce, bytes32 indexed depositTxHash, address indexed recipient, uint256 amount, uint256 gasDropped)',
  'event Burned(uint256 indexed nonce, address indexed sender, address indexed bscRecipient, uint256 amount)',
  'error AlreadyProcessed(uint256 sourceNonce)',
  'error BridgePaused()',
  'error SingleLimitExceeded(uint256 amount, uint256 limit)',
  'error DailyLimitExceeded(uint256 requested, uint256 available)',
  'error InvalidSignatureCount()',
  'error InvalidSignature()',
  'error UnsortedOrDuplicateSigner()',
]);

export const erc20BalanceAbi = parseAbi([
  'function balanceOf(address owner) view returns (uint256)',
]);

export const multicall3Abi = parseAbi([
  'function getEthBalance(address addr) view returns (uint256 balance)',
  'function getBlockNumber() view returns (uint256 blockNumber)',
]);

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import test from 'node:test';
import { kronBridgeAbi, kronBridgeVaultAbi, kronUsdtAbi } from '../src/config/abis.ts';
import { KRON_EVM_PRECOMPILES, KRON_GENESIS_PREDEPLOYS } from '../src/config/precompiles.ts';

const deploymentsDir = resolve(import.meta.dirname, '../../deployments');
const abisDir = resolve(deploymentsDir, 'abis');

interface AbiParam {
  type: string;
  indexed?: boolean;
}

interface AbiEntry {
  type: string;
  name?: string;
  inputs?: readonly AbiParam[];
  outputs?: readonly AbiParam[];
  stateMutability?: string;
}

function readExportedAbi(fileName: string): AbiEntry[] {
  return JSON.parse(readFileSync(resolve(abisDir, fileName), 'utf8')) as AbiEntry[];
}

function normalizeEntry(entry: AbiEntry) {
  return {
    type: entry.type,
    name: entry.name ?? '',
    stateMutability: entry.stateMutability ?? '',
    inputs: (entry.inputs ?? []).map((param) => ({
      type: param.type,
      indexed: Boolean(param.indexed),
    })),
    outputs: (entry.outputs ?? []).map((param) => param.type),
  };
}

function assertAbiSubsetMatches(subset: readonly AbiEntry[], exported: readonly AbiEntry[], label: string): void {
  const exportedMap = new Map(
    exported.map((entry) => {
      const normalized = normalizeEntry(entry);
      return [`${normalized.type}:${normalized.name}`, normalized];
    }),
  );

  for (const item of subset) {
    const expected = normalizeEntry(item);
    const actual = exportedMap.get(`${expected.type}:${expected.name}`);
    assert.ok(actual, `${label} missing ${expected.type} ${expected.name} in exported JSON`);
    assert.deepStrictEqual(expected, actual, `${label} signature mismatch for ${expected.type} ${expected.name}`);
  }
}

test('backend parseAbi subsets strictly match deployments/abis/*.json', () => {
  assertAbiSubsetMatches(kronUsdtAbi as readonly AbiEntry[], readExportedAbi('KronUSDT.json'), 'KronUSDT');
  assertAbiSubsetMatches(
    kronBridgeVaultAbi as readonly AbiEntry[],
    readExportedAbi('KronBridgeVault.json'),
    'KronBridgeVault',
  );
  assertAbiSubsetMatches(kronBridgeAbi as readonly AbiEntry[], readExportedAbi('KronBridge.json'), 'KronBridge');
});

test('backend precompile constants stay synchronized with deployments/precompiles.json', () => {
  const manifest = JSON.parse(readFileSync(resolve(deploymentsDir, 'precompiles.json'), 'utf8')) as {
    genesisPredeploys: Record<string, { address: string }>;
    evmPrecompiles: Array<{ name: string; address: string }>;
  };

  const expectedPredeploys = Object.fromEntries(
    Object.entries(manifest.genesisPredeploys).map(([key, item]) => [key, item.address]),
  );
  assert.deepStrictEqual(KRON_GENESIS_PREDEPLOYS, expectedPredeploys);

  const expectedPrecompiles = Object.fromEntries(
    manifest.evmPrecompiles.map((item) => [item.name, item.address]),
  );
  assert.deepStrictEqual(KRON_EVM_PRECOMPILES, expectedPrecompiles);
});

import { z } from 'zod';
import { isAddress } from 'viem';

export const statusQuerySchema = z.object({
  txHash: z.string().regex(/^0x[0-9a-fA-F]{64}$/, 'txHash must be a 32-byte 0x-prefixed hex string'),
});

export const historyQuerySchema = z.object({
  address: z.string().refine((value) => isAddress(value), 'address must be a valid EVM address'),
  limit: z.coerce.number().int().min(1).max(100).default(20),
  offset: z.coerce.number().int().min(0).default(0),
});

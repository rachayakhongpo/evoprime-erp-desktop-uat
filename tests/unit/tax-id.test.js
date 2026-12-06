import { describe, expect, it } from 'vitest';
import { taxIdError } from '../../src/shared/utils/tax-id.js';

describe('Tax identification numbers', () => {
  it('accepts 13 digits including a leading zero and allows an omitted value', () => {
    expect(taxIdError('0101234567890')).toBeNull();
    expect(taxIdError(null)).toBeNull();
  });

  it('reports a value longer than 13 digits immediately', () => {
    expect(taxIdError('01012345678901')).toContain('เกิน 13');
  });

  it('rejects a nonnumeric or short value', () => {
    expect(taxIdError('01012345678AB')).toBeTruthy();
    expect(taxIdError('0101234567')).toBeTruthy();
  });
});

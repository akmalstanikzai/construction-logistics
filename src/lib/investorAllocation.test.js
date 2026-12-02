import { test } from 'node:test'
import assert from 'node:assert/strict'
import { allocateInvestorPool } from './investorAllocation.js'

test('15% average receives 15% of both profit and loss', () => {
  const snapshot = { rows: [{ id: 'a', weighted_percentage: 15 }, { id: 'b', weighted_percentage: 85 }] }
  assert.deepEqual(allocateInvestorPool(snapshot, 100).map((row) => row.allocation), [15, 85])
  assert.deepEqual(allocateInvestorPool(snapshot, -100).map((row) => row.allocation), [-15, -85])
})
test('unfunded days remain unallocated and rounding preserves cents', () => {
  const snapshot = { rows: [{ id: 'a', weighted_percentage: 20 }, { id: 'b', weighted_percentage: 30 }], unallocated_percentage: 50 }
  for (const amount of [0.01, -0.01, 123.45, -123.45, 0]) {
    const rows = allocateInvestorPool(snapshot, amount)
    assert.equal(rows.reduce((sum, row) => sum + Math.round(row.allocation * 100), 0), Math.round(amount * 100))
  }
  assert.equal(allocateInvestorPool(snapshot, 100)[2].allocation, 50)
})
test('no investors leaves the entire amount unallocated', () => {
  assert.equal(allocateInvestorPool({ rows: [], unallocated_percentage: 100 }, 250)[0].allocation, 250)
})

import assert from 'node:assert/strict'
import { test } from 'node:test'
import { additionalExpenseCash } from './expenseCash.js'

const investors = (amount) => ({ expense_type: 'miscellaneous', amount, funding_partner_id: null })
const partner = (amount) => ({ expense_type: 'miscellaneous', amount, funding_partner_id: 'partner-id' })

test('partner-funded expenses require no investor cash even when larger than cash in hand', () => {
  assert.equal(additionalExpenseCash(undefined, partner(100000)), 0)
  assert.equal(additionalExpenseCash(partner(100), partner(5000)), 0)
  assert.equal(additionalExpenseCash(partner(100), undefined), 0)
})
test('changing funding source refunds or charges the full investor-funded amount', () => {
  assert.equal(additionalExpenseCash(investors(100), partner(150)), -100)
  assert.equal(additionalExpenseCash(partner(100), investors(150)), 150)
  assert.equal(additionalExpenseCash(investors(100), investors(150)), 50)
  assert.equal(additionalExpenseCash(investors(100), undefined), -100)
})
test('tax remains excluded from company cash', () => {
  assert.equal(additionalExpenseCash(undefined, { ...investors(5000), expense_type: 'tax' }), 0)
})

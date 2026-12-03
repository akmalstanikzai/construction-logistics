import { test } from 'node:test'
import assert from 'node:assert/strict'
import { investmentTotals, investmentLabel } from './investmentBalance.js'

test('settled profit and loss change balances without being counted as deposits or withdrawals', () => {
  const entries = [
    { amount: 200, kind: 'deposit' },
    { amount: 50, kind: 'withdrawal' },
    { amount: 30, kind: 'deposit', settlement_project_id: 'profit-project' },
    { amount: 10, kind: 'withdrawal', settlement_project_id: 'loss-project' },
  ]
  assert.deepEqual(investmentTotals(entries), { added: 200, withdrawn: 50, profit: 30, loss: 10, balance: 170 })
  assert.deepEqual(entries.map(investmentLabel), ['Investment added', 'Withdrawal', 'Project profit', 'Project loss'])
})

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { projectCardTotals } from './projectCardTotals.js'

const project = {
  total_price: 1000,
  project_expenses: [{ expense_type: 'security', amount: '100.10' }, { expense_type: 'goods_purchases', amount: '200.20' }, { expense_type: 'miscellaneous', amount: '0.10' }],
  project_financial_settings: { tax_percentage: 5 },
  project_expense_types: [{ expense_type: 'tax', enabled: true }],
}

test('investment excludes tax; expenses exclude guarantee and include enabled tax', () => {
  assert.deepEqual(projectCardTotals(project), { investment: 300.4, expenses: 250.3 })
})

test('disabled tax is excluded even when a saved rate exists', () => {
  assert.deepEqual(projectCardTotals({ ...project, project_expense_types: [{ expense_type: 'tax', enabled: false }] }), { investment: 300.4, expenses: 200.3 })
})

test('missing prices, expenses and settings start at zero', () => {
  assert.deepEqual(projectCardTotals({}), { investment: 0, expenses: 0 })
})

test('supports settings returned as a relation array and rounds tax to cents', () => {
  assert.deepEqual(projectCardTotals({ ...project, total_price: 100.1, project_financial_settings: [{ tax_percentage: 2.5 }] }), { investment: 300.4, expenses: 202.8 })
})

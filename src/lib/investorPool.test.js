import { test } from 'node:test'
import assert from 'node:assert/strict'
import { outstandingInvestorPrincipal, investorPoolBalances } from './investorPool.js'
import { loadInvestorPool, readPoolRows } from './investorPoolData.js'

const investors = [
  { id: 'a', investments: [{ amount: 600, kind: 'deposit' }] },
  { id: 'b', investments: [{ amount: 400, kind: 'deposit' }] },
]
const project = { id: 'p', name: 'Project', status: 'in_progress' }
const expense = { project_id: 'p', expense_type: 'goods_purchases', amount: 300 }
const shares = { rows: [{ id: 'a', weighted_percentage: 60 }, { id: 'b', weighted_percentage: 40 }] }
const balances = (projects, entries = investors, weights = shares) => investorPoolBalances(entries, projects, new Map([['p', weights]]))

test('new investment amounts stay in cash before project spending', () => {
  const pool = balances([])
  assert.deepEqual(pool.rows, [
    { id: 'a', cash: 600, invested: 0, total: 600 },
    { id: 'b', cash: 400, invested: 0, total: 400 },
  ])
  assert.equal(pool.cash, 1000)
  assert.equal(pool.invested, 0)
  assert.equal(pool.total, 1000)
})

test('expenses move cash into invested balances using time-weighted project shares', () => {
  const projects = outstandingInvestorPrincipal([project], [expense], [])
  const pool = balances(projects)
  assert.deepEqual(pool.rows, [
    { id: 'a', cash: 420, invested: 180, total: 600 },
    { id: 'b', cash: 280, invested: 120, total: 400 },
  ])
  assert.equal(pool.cash, 700)
  assert.equal(pool.invested, 300)
  assert.equal(pool.total, 1000)
  const weighted = balances(projects, investors, { rows: [{ id: 'a', weighted_percentage: 75 }, { id: 'b', weighted_percentage: 25 }] })
  assert.equal(weighted.rows[0].invested, 225) // Time matters, not just the 60% deposit share.
})

test('installments return principal to cash without recognizing unrealized profit', () => {
  const pool = balances(outstandingInvestorPrincipal([project], [expense], [{ project_id: 'p', amount: 100 }]))
  assert.equal(pool.cash, 800)
  assert.equal(pool.invested, 200)
  assert.equal(pool.rows[0].cash, 480)
  const fullyReturned = balances(outstandingInvestorPrincipal([project], [expense], [{ project_id: 'p', amount: 500 }]))
  assert.equal(fullyReturned.cash, 1000)
  assert.equal(fullyReturned.invested, 0)
  assert.equal(fullyReturned.total, 1000)
})

test('completion clears principal and includes posted investor profit and loss exactly once', () => {
  for (const [kind, expected] of [['deposit', 1050], ['withdrawal', 950]]) {
    const entries = investors.map((investor) => ({ ...investor, investments: [...investor.investments, { amount: investor.id === 'a' ? 30 : 20, kind, settlement_project_id: 'p' }] }))
    const pool = balances(outstandingInvestorPrincipal([{ ...project, status: 'completed', investor_settlement: { cash_return: 350 } }], [expense], [{ project_id: 'p', amount: 100 }]), entries)
    assert.equal(pool.cash, expected)
    assert.equal(pool.total, expected)
    assert.equal(pool.invested, 0)
  }
})

test('guarantees use investor principal; tax and partner-funded expenses do not', () => {
  const projects = outstandingInvestorPrincipal([project], [expense,
    { ...expense, expense_type: 'security', amount: 50 },
    { ...expense, expense_type: 'tax', amount: 30 },
    { ...expense, funding_partner_id: 'partner', amount: 200 },
  ], [])
  assert.equal(projects[0].principal, 350)
})

test('withdrawals reduce total and cash without reducing outstanding principal', () => {
  const entries = investors.map((investor) => ({ ...investor, investments: [...investor.investments, { amount: 50, kind: 'withdrawal' }] }))
  const pool = balances(outstandingInvestorPrincipal([project], [expense], []), entries)
  assert.equal(pool.total, 900)
  assert.equal(pool.invested, 300)
  assert.equal(pool.cash, 600)
})

test('rounding reconciles every investor and page total to cents across projects', () => {
  const projects = [{ ...project, principal: 0.01 }, { ...project, id: 'q', principal: 0.02 }]
  const weights = new Map(projects.map((item) => [item.id, shares]))
  const pool = investorPoolBalances(investors, projects, weights)
  for (const field of ['cash', 'invested', 'total']) {
    assert.equal(pool.rows.reduce((sum, row) => sum + Math.round(row[field] * 100), 0), Math.round(pool[field] * 100))
  }
  for (const row of pool.rows) assert.equal(Math.round(row.cash * 100) + Math.round(row.invested * 100), Math.round(row.total * 100))
})

test('missing history and unfunded days never silently invent individual balances', () => {
  const projects = [{ ...project, principal: 300 }]
  const missing = balances(projects, investors, { unavailable: 'Missing start date' })
  assert.deepEqual(missing.unavailableProjects, ['Project'])
  assert.equal(missing.rows[0].cash, null)
  assert.equal(missing.invested, 300)
  const unfunded = balances(projects, investors, { rows: [{ id: 'a', weighted_percentage: 50 }], unallocated_percentage: 50 })
  assert.equal(unfunded.unallocated, 150)
  assert.equal(unfunded.rows[0].invested, null)
})

function fakeClient(tables, rpc) {
  return {
    from: (table) => ({ select: () => ({ order: () => ({ range: async (start, end) => ({ data: tables[table].slice(start, end + 1), error: null }) }) }) }),
    rpc,
  }
}

test('financial queries read beyond the default API page size', async () => {
  const rows = Array.from({ length: 2001 }, (_, id) => ({ id }))
  assert.equal((await readPoolRows(fakeClient({ entries: rows }), 'entries', 'id')).length, 2001)
})

test('loader uses frozen submitted shares and live open-project shares', async () => {
  const calls = []
  const client = fakeClient({
    projects: [{ ...project, status: 'submitted', investor_share_snapshot: shares }, { ...project, id: 'q' }],
    project_expenses: [expense, { ...expense, project_id: 'q', amount: 100 }],
    project_installments: [{ project_id: 'p', amount: 50 }],
  }, async (name, params) => { calls.push([name, params]); return { data: shares, error: null } })
  const pool = await loadInvestorPool(client, investors)
  assert.deepEqual(calls, [['project_investor_shares', { p_project_id: 'q' }]])
  assert.equal(pool.invested, 350)
  assert.equal(pool.cash, 650)
})

test('loader propagates failed share queries instead of showing a zero invested balance', async () => {
  const client = fakeClient({ projects: [project], project_expenses: [expense], project_installments: [] }, async () => ({ data: null, error: { message: 'Could not load shares' } }))
  await assert.rejects(loadInvestorPool(client, investors), /Could not load shares/)
})

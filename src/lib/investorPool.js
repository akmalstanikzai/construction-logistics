import { expenseCashCost } from './expenseCash.js'
import { allocateInvestorPool } from './investorAllocation.js'
import { investmentTotals } from './investmentBalance.js'

const cents = (amount) => Math.round(Number(amount || 0) * 100)

// Only principal still held in open projects belongs in invested balance.
// Tax is calculated separately; partner-funded expenses never use this pool.
export function outstandingInvestorPrincipal(projects, expenses, installments) {
  const spent = new Map()
  const returned = new Map()
  for (const expense of expenses) {
    spent.set(expense.project_id, (spent.get(expense.project_id) || 0) + cents(expenseCashCost(expense)))
  }
  for (const installment of installments) {
    returned.set(installment.project_id, (returned.get(installment.project_id) || 0) + cents(installment.amount))
  }
  return projects.filter((project) => project.status !== 'completed' && !project.investor_settlement).map((project) => ({
    ...project,
    principal: Math.max(0, (spent.get(project.id) || 0) - (returned.get(project.id) || 0)) / 100,
  })).filter((project) => project.principal > 0)
}

export function investorPoolBalances(investors, projects, sharesByProject) {
  const investedByInvestor = new Map(investors.map((investor) => [investor.id, 0]))
  let investedCents = 0
  let unallocatedCents = 0
  const unavailableProjects = []
  for (const project of projects) {
    investedCents += cents(project.principal)
    const shares = sharesByProject.get(project.id)
    if (!shares || shares.unavailable) {
      unavailableProjects.push(project.name)
      continue
    }
    for (const row of allocateInvestorPool(shares, project.principal)) {
      if (investedByInvestor.has(row.id)) {
        investedByInvestor.set(row.id, investedByInvestor.get(row.id) + cents(row.allocation))
      } else {
        unallocatedCents += cents(row.allocation)
      }
    }
  }
  const complete = !unavailableProjects.length && !unallocatedCents
  const rows = investors.map((investor) => {
    const totalCents = cents(investmentTotals(investor.investments).balance)
    const invested = investedByInvestor.get(investor.id)
    return { id: investor.id, total: totalCents / 100, invested: complete ? invested / 100 : null, cash: complete ? (totalCents - invested) / 100 : null }
  })
  const totalCents = rows.reduce((sum, row) => sum + cents(row.total), 0)
  return {
    rows,
    total: totalCents / 100,
    invested: investedCents / 100,
    cash: (totalCents - investedCents) / 100,
    unallocated: unallocatedCents / 100,
    unavailableProjects,
  }
}

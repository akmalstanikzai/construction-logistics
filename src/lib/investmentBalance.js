export function investmentTotals(investments) {
  return investments.reduce((totals, item) => {
    const value = Number(item.amount)
    const debit = item.kind === 'withdrawal'
    totals[item.settlement_project_id ? (debit ? 'loss' : 'profit') : (debit ? 'withdrawn' : 'added')] += value
    totals.balance += debit ? -value : value
    return totals
  }, { added: 0, withdrawn: 0, profit: 0, loss: 0, balance: 0 })
}

export function investmentLabel(item) {
  if (item.settlement_project_id) return item.kind === 'withdrawal' ? 'Project loss' : 'Project profit'
  return item.kind === 'withdrawal' ? 'Withdrawal' : 'Investment added'
}

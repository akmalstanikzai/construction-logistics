export function expenseCashCost(expense) {
  if (!expense || expense.expense_type === 'tax' || expense.funding_partner_id) return 0
  return Number(expense.amount || 0)
}

export function additionalExpenseCash(previous, next) {
  return expenseCashCost(next) - expenseCashCost(previous)
}

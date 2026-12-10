// Expense records include the recoverable guarantee; tax is calculated separately.
export function projectCardTotals(project) {
  let investmentCents = 0
  let expenseCents = 0
  for (const entry of project.project_expenses || []) {
    if (entry.expense_type === 'tax') continue
    const cents = Math.round(Number(entry.amount || 0) * 100)
    investmentCents += cents
    if (entry.expense_type !== 'security') expenseCents += cents
  }
  const taxEnabled = project.project_expense_types?.some((entry) => entry.expense_type === 'tax' && entry.enabled)
  const settings = Array.isArray(project.project_financial_settings) ? project.project_financial_settings[0] : project.project_financial_settings
  const taxCents = taxEnabled ? Math.round((Number(project.total_price || 0) * Number(settings?.tax_percentage || 0) / 100 + Number.EPSILON) * 100) : 0
  return { investment: investmentCents / 100, expenses: (expenseCents + taxCents) / 100 }
}

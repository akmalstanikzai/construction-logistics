// Funding percentages use recorded payments. Calculated tax reduces the net
// result but has no recorded payer, so it cannot establish a funding share.
export function allocateMusharekah(expenses, partners, netResult, deductions = null) {
  const sources = new Map([
    ['', { id: '', name: 'Investors balance', expenseCents: 0 }],
    ...[...partners].sort((a, b) => a.id.localeCompare(b.id)).map((partner) => [partner.id, { id: partner.id, name: `${partner.first_name} ${partner.last_name}`, expenseCents: 0 }]),
  ])
  for (const expense of expenses) {
    const id = expense.funding_partner_id || ''
    if (!sources.has(id)) sources.set(id, { id, name: 'Partner (record unavailable)', expenseCents: 0 })
    sources.get(id).expenseCents += Math.round(Number(expense.amount || 0) * 100)
  }
  const rows = [...sources.values()]
  const totalCents = rows.reduce((sum, row) => sum + row.expenseCents, 0)
  const resultCents = Math.round(Math.abs(netResult) * 100)
  const sign = netResult < 0 ? -1 : 1
  const allocations = rows.map((row) => {
    const exact = totalCents > 0 ? resultCents * row.expenseCents / totalCents : 0
    return { ...row, amount: row.expenseCents / 100, percentage: totalCents > 0 ? row.expenseCents / totalCents * 100 : 0, cents: Math.floor(exact), remainder: exact - Math.floor(exact) }
  })
  if (totalCents > 0) {
    const remaining = resultCents - allocations.reduce((sum, row) => sum + row.cents, 0)
    const ranked = [...allocations].sort((a, b) => b.remainder - a.remainder)
    for (let index = 0; index < remaining; index++) ranked[index].cents++
  }
  const allocatedRows = allocations.map(({ cents, remainder: _remainder, expenseCents: _expenseCents, ...row }) => ({ ...row, allocation: sign * cents / 100 }))
  if (deductions && netResult > 0) {
    const investor = allocatedRows.find((row) => row.id === '')
    const grossCents = Math.round(investor.allocation * 100)
    const charityCents = Math.round(grossCents * Number(deductions.charity_percentage || 0) / 100)
    const remunerationCents = Math.round((grossCents - charityCents) * Number(deductions.investor_percentage || 0) / 100)
    investor.allocation = (grossCents - charityCents - remunerationCents) / 100
  }
  return { totalFunded: totalCents / 100, rows: allocatedRows }
}

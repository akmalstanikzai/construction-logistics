// Preserve unfunded days as an explicit unallocated share. Largest-remainder
// rounding keeps signed allocations, including losses, equal to the pool total.
export function allocateInvestorPool(snapshot, amount) {
  const rows = (snapshot?.rows || []).map((row) => ({ ...row, percentage: Number(row.weighted_percentage) }))
  const unallocated = Number(snapshot?.unallocated_percentage || 0)
  if (unallocated > 0 || !rows.length) rows.push({ id: 'unallocated', name: 'Unallocated (no invested balance)', percentage: unallocated || 100 })
  const cents = Math.round(Math.abs(amount) * 100)
  const total = rows.reduce((sum, row) => sum + row.percentage, 0)
  const allocations = rows.map((row) => {
    const exact = total ? cents * row.percentage / total : 0
    return { ...row, cents: Math.floor(exact), remainder: exact - Math.floor(exact) }
  })
  const ranked = [...allocations].sort((a, b) => b.remainder - a.remainder)
  const left = cents - allocations.reduce((sum, row) => sum + row.cents, 0)
  for (let index = 0; index < left; index++) ranked[index % ranked.length].cents++
  return allocations.map((row) => ({ ...row, allocation: (amount < 0 ? -1 : 1) * row.cents / 100 }))
}

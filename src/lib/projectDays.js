const dayMs = 86400000
export function kabulDate(now = new Date()) {
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: 'Asia/Kabul', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(now)
  const value = (type) => parts.find((part) => part.type === type).value
  return `${value('year')}-${value('month')}-${value('day')}`
}

export function projectDays(startDate, today) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(startDate || '')) return null
  const start = Date.parse(`${startDate}T00:00:00Z`)
  const current = Date.parse(`${today}T00:00:00Z`)
  if (!Number.isFinite(start) || !Number.isFinite(current) || new Date(start).toISOString().slice(0, 10) !== startDate) return null
  const difference = Math.round((current - start) / dayMs)
  return { elapsed: Math.max(difference, 0), startsIn: Math.max(-difference, 0) }
}

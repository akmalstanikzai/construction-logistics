import assert from 'node:assert/strict'
import { test } from 'node:test'
import { kabulDate, projectDays } from './projectDays.js'

test('elapsed days count full calendar days since the start date', () => {
  assert.deepEqual(projectDays('2026-12-09', '2026-12-09'), { elapsed: 0, startsIn: 0 })
  assert.equal(projectDays('2026-12-09', '2026-12-10').elapsed, 1)
  assert.equal(projectDays('2026-12-09', '2027-01-23').elapsed, 45)
})
test('future starts, leap days, and missing dates are handled', () => {
  assert.equal(projectDays('2026-12-10', '2026-12-09').startsIn, 1)
  assert.equal(projectDays('2026-12-10', '2026-12-09').elapsed, 0)
  assert.equal(projectDays('2024-02-28', '2024-03-01').elapsed, 2)
  assert.equal(projectDays('', '2026-12-09'), null)
  assert.equal(projectDays('2026-02-30', '2026-12-09'), null)
})
test('the day changes at Kabul midnight rather than the device timezone', () => {
  assert.equal(kabulDate(new Date('2026-12-08T19:29:00Z')), '2026-12-08')
  assert.equal(kabulDate(new Date('2026-12-08T19:30:00Z')), '2026-12-09')
})

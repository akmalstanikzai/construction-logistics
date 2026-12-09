import assert from 'node:assert/strict'
import { test } from 'node:test'
import worker from './index.js'

// Exercise the real route and caller-token access checks against fake provider I/O.
test('facilitator NID route authenticates, resolves the facilitator, and reads its R2 object', async () => {
  const originalFetch = globalThis.fetch
  const id = '12345678-1234-4123-8123-123456789012'
  const calls = []
  globalThis.fetch = async (url, options) => {
    calls.push(url)
    assert.equal(options.headers.Authorization, 'Bearer caller-token')
    if (url.endsWith('/auth/v1/user')) return Response.json({ id: 'user-id' })
    assert.ok(url.includes(`/rest/v1/facilitators?id=eq.${id}`))
    return Response.json([{ id, nic_r2_key: `facilitators/${id}/file` }])
  }
  const env = { APP_ORIGINS: 'https://app.test', SUPABASE_URL: 'https://database.test', SUPABASE_PUBLISHABLE_KEY: 'public-key', NIC_DOCUMENTS: {
    get: async (key) => { assert.equal(key, `facilitators/${id}/file`); return { body: 'document', httpMetadata: { contentType: 'application/pdf' } } },
  } }
  try {
    const request = new Request(`https://worker.test/facilitators/${id}/nic`, { headers: { Origin: 'https://app.test', Authorization: 'Bearer caller-token' } })
    const response = await worker.fetch(request, env)
    assert.equal(response.status, 200)
    assert.equal(await response.text(), 'document')
    assert.equal(response.headers.get('Content-Type'), 'application/pdf')
    assert.equal(calls.length, 2)
    const denied = await worker.fetch(new Request(request.url, { headers: { Origin: 'https://app.test' } }), env)
    assert.equal(denied.status, 401)
    assert.equal(calls.length, 2)
  } finally { globalThis.fetch = originalFetch }
})

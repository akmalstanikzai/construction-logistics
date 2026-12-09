import assert from 'node:assert/strict'
import { test } from 'node:test'
import worker from './index.js'

test('private photos support upload, replacement, reading, removal and reject invalid access/files', async () => {
  const originalFetch = globalThis.fetch
  const id = '12345678-1234-4123-8123-123456789012'
  const origin = 'https://app.test'
  const objects = new Map()
  let key = null
  let denyRecord = false
  let failUpdate = false
  globalThis.fetch = async (url, options) => {
    assert.equal(options.headers.Authorization, 'Bearer token')
    if (url.endsWith('/auth/v1/user')) return Response.json({ id: 'user' })
    if (options.method === 'PATCH') {
      if (failUpdate) return Response.json([])
      key = JSON.parse(options.body).photo_r2_key
      return Response.json([{ id, photo_r2_key: key }])
    }
    return Response.json(denyRecord ? [] : [{ id, photo_r2_key: key }])
  }
  const env = { APP_ORIGINS: origin, SUPABASE_URL: 'https://db.test', SUPABASE_PUBLISHABLE_KEY: 'public', NIC_DOCUMENTS: {
    put: async (name, file, metadata) => { objects.set(name, { body: await file.arrayBuffer(), httpMetadata: metadata.httpMetadata }); return {} },
    get: async name => objects.get(name), delete: async name => objects.delete(name),
  } }
  const request = (kind, method = 'GET', file, authenticated = true) => {
    const body = file ? new FormData() : undefined
    if (body) body.append('file', file)
    return new Request(`https://worker.test/${kind}/${id}/photo`, { method, body, headers: { Origin: origin, ...(authenticated ? { Authorization: 'Bearer token' } : {}) } })
  }
  const png = () => new File([new Uint8Array([137,80,78,71,13,10,26,10,0,0,0,0])], 'photo.png', { type: 'image/png' })
  try {
    assert.equal((await worker.fetch(request('partners', 'GET', null, false), env)).status, 401)
    denyRecord = true
    assert.equal((await worker.fetch(request('partners'), env)).status, 404)
    denyRecord = false
    for (const kind of ['investors', 'muzaribs', 'partners']) {
      assert.equal((await worker.fetch(request(kind, 'POST', new File(['%PDF-'], 'x.pdf', { type: 'application/pdf' })), env)).status, 415)
      assert.equal((await worker.fetch(request(kind, 'POST', new File(['fake'], 'x.png', { type: 'image/png' })), env)).status, 415)
      assert.equal((await worker.fetch(request(kind, 'POST', new File([new Uint8Array(5 * 1024 * 1024 + 1)], 'x.png', { type: 'image/png' })), env)).status, 413)
      assert.equal((await worker.fetch(request(kind, 'POST', png()), env)).status, 201)
      const oldKey = key
      failUpdate = true
      assert.equal((await worker.fetch(request(kind, 'POST', png()), env)).status, 409)
      assert.equal(key, oldKey)
      assert.equal(objects.size, 1)
      failUpdate = false
      assert.equal((await worker.fetch(request(kind, 'POST', png()), env)).status, 201)
      assert.notEqual(key, oldKey)
      assert.equal(objects.has(oldKey), false)
      const read = await worker.fetch(request(kind), env)
      assert.equal(read.status, 200)
      assert.equal(read.headers.get('Content-Type'), 'image/png')
      assert.match(read.headers.get('Content-Disposition'), /^inline/)
      assert.equal((await worker.fetch(request(kind, 'DELETE'), env)).status, 200)
      assert.equal(key, null)
      assert.equal(objects.size, 0)
    }
  } finally { globalThis.fetch = originalFetch }
})

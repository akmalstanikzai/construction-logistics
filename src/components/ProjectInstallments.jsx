import { useState } from 'react'
import { supabase } from '../supabase'

const money = (value) => Number(value).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const emptyReceipt = () => ({ id: crypto.randomUUID(), amount: '', date: '', note: '' })

export default function ProjectInstallments({ project, onSaved }) {
  const [form, setForm] = useState(emptyReceipt)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const receipts = project.installments
  const received = receipts.reduce((sum, item) => sum + Number(item.amount), 0)
  const remaining = Math.round((Number(project.total_price || 0) - received) * 100) / 100

  async function save(event) {
    event.preventDefault()
    setError(''); setNotice('')
    const amount = Number(form.amount)
    if (!Number.isFinite(amount) || amount <= 0 || amount > remaining || !form.date) {
      setError('Enter a receipt date and a positive amount no greater than the remaining project amount.')
      return
    }
    setBusy(true)
    try {
      const { error: saveError } = await supabase.rpc('record_project_installment', {
        p_id: form.id, p_project_id: project.id, p_amount: amount, p_date: form.date, p_note: form.note.trim(),
      })
      if (saveError) throw saveError
      setForm(emptyReceipt())
      window.dispatchEvent(new Event('cash-changed'))
      await onSaved()
      setNotice('Installment received and added to cash. Investor balances will update on completion.')
    } catch (saveError) { setError(saveError.message) }
    finally { setBusy(false) }
  }

  return <section className="project-installments" aria-label="Project installments">
    <h3>Installments</h3>
    <div className="settlement-summary"><div><span>Received in installments</span><strong>{money(received)}</strong></div><div><span>{project.status === 'completed' ? 'Remaining before final completion' : 'Remaining project amount'}</span><strong>{money(remaining)}</strong></div></div>
    <p className="profit-help">Receipts increase cash immediately. The full project price is used to calculate investor profit or loss on completion.</p>
    {receipts.length ? <ul className="installment-history">{receipts.map((item) => <li key={item.id}><div><strong>{money(item.amount)}</strong><span>{item.received_date}</span></div>{item.note && <p>{item.note}</p>}</li>)}</ul> : <p className="investment-empty">No installments received yet.</p>}
    {project.status === 'submitted' && remaining > 0 && <form className="investor-form" onSubmit={save}>
      <div className="form-two-col"><label>Installment amount<input required type="number" min="0.01" max={remaining} step="0.01" value={form.amount} disabled={busy} onChange={(event) => setForm({ ...form, amount: event.target.value })} /></label><label>Receipt date<input required type="date" value={form.date} disabled={busy} onChange={(event) => setForm({ ...form, date: event.target.value })} /></label></div>
      <label className="full-label">Note (optional)<textarea rows="2" value={form.note} disabled={busy} onChange={(event) => setForm({ ...form, note: event.target.value })} /></label>
      <div><button className="add-investor-button" disabled={busy} type="submit">{busy ? 'Saving…' : 'Receive installment'}</button></div>
    </form>}
    {project.status === 'submitted' && remaining === 0 && <p role="status">The full project amount has been received. Complete the project to settle investor profit or loss.</p>}
    {error && <p className="error-message" role="alert">{error}</p>}
    {notice && <p className="investors-notice" role="status">{notice}</p>}
  </section>
}

import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'

const money = (value) => Number(value || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

const operations = {
  overview: { title: 'Remuneration balances', label: 'View balances', description: 'Review earned, paid, and unpaid remuneration. Payments use only this separate remuneration pool.' },
  percentages: { title: 'Set distribution percentages', label: 'Change settings', description: 'Choose how remuneration is divided between the Manager and facilitators. Saving percentages does not make a payment.' },
  payments: { title: 'Make a remuneration payment', label: 'Record a payment', description: 'Choose the Manager or a facilitator below, then enter the amount and payment date.' },
  history: { title: 'Payment history', label: 'View records', description: 'Review the latest 50 recorded payments. These amounts have already been deducted from remuneration.' },
}

export default function RemunerationDistribution({ facilitatorTotals, view = 'overview' }) {
  const operation = operations[view] || operations.overview
  const [status, setStatus] = useState(null)
  const [history, setHistory] = useState([])
  const [rates, setRates] = useState({ company: '', facilitators: '' })
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  const [busy, setBusy] = useState(false)
  const [payment, setPayment] = useState(null)
  const load = useCallback(async (refreshRates = true) => {
    const [distribution, payments] = await Promise.all([
      supabase.rpc('remuneration_distribution_status'),
      supabase.from('remuneration_withdrawals').select('id, recipient, amount, withdrawal_date, note, created_at, facilitators(first_name, last_name)').order('created_at', { ascending: false }).limit(50),
    ])
    const failure = distribution.error || payments.error
    if (failure) { setError(failure.message); return }
    setStatus(distribution.data); setHistory(payments.data); setError('')
    setPayment((current) => {
      if (!current) return null
      const recipient = current.recipient === 'company' ? distribution.data.company : distribution.data.facilitators.find((person) => person.id === current.facilitatorId)
      return { ...current, payable: Number(recipient?.payable || 0) }
    })
    if (refreshRates) setRates({ company: distribution.data.company_percentage ?? '', facilitators: distribution.data.facilitator_percentage ?? '' })
  }, [setError])
  useEffect(() => {
    // oxlint-disable-next-line react/set-state-in-effect -- Refresh server allocations when the facilitator register changes.
    load()
    const refresh = () => load(false)
    const timer = window.setInterval(refresh, 30000)
    window.addEventListener('focus', refresh)
    return () => { window.clearInterval(timer); window.removeEventListener('focus', refresh) }
  }, [load, facilitatorTotals])

  function updateRate(field, value) {
    const other = field === 'company' ? 'facilitators' : 'company'
    if (value === '') { setRates({ company: '', facilitators: '' }); return }
    const amount = Number(value)
    if (!Number.isFinite(amount)) return
    const hundredths = Math.round(Math.min(100, Math.max(0, amount)) * 100)
    setRates({ [field]: amount === hundredths / 100 ? value : String(hundredths / 100), [other]: String((10000 - hundredths) / 100) })
  }

  async function saveRates(event) {
    event.preventDefault(); setError(''); setNotice('')
    const company = Number(rates.company); const facilitators = Number(rates.facilitators)
    if (rates.company === '' || rates.facilitators === '' || !Number.isFinite(company) || !Number.isFinite(facilitators) || company < 0 || facilitators < 0 || company > 100 || facilitators > 100 || Math.abs(company + facilitators - 100) > 0.00001) {
      setError('Manager and facilitator percentages must total 100%.'); return
    }
    setBusy(true)
    try {
      const { error: saveError } = await supabase.rpc('save_remuneration_split', { p_company: company, p_facilitators: facilitators })
      if (saveError) throw saveError
      await load()
      setNotice(status.company_percentage === null ? 'Percentages saved and existing remuneration allocated. Later changes apply only to future completed projects.' : 'Percentages saved for future completed projects. Existing shares remain unchanged.')
    } catch (failure) { setError(failure.message) }
    finally { setBusy(false) }
  }

  async function payRemuneration(event) {
    event.preventDefault(); setError(''); setNotice('')
    const amount = Number(payment.amount)
    if (!Number.isFinite(amount) || amount <= 0 || amount > payment.payable || !payment.date) { setError('Enter a date and a positive amount within the unpaid remuneration balance.'); return }
    setBusy(true)
    try {
      const { error: saveError } = await supabase.rpc('pay_remuneration', {
        p_id: payment.id, p_recipient: payment.recipient, p_facilitator_id: payment.facilitatorId,
        p_amount: amount, p_date: payment.date, p_note: payment.note.trim(),
      })
      if (saveError) throw saveError
      setPayment(null)
      await load()
      setNotice('Payment recorded. Remuneration has been reduced; cash and investor balances are unchanged.')
    } catch (failure) { setError(failure.message) }
    finally { setBusy(false) }
  }
  function startPayment(recipient, person) {
    setError(''); setNotice('')
    setPayment({ id: crypto.randomUUID(), recipient, facilitatorId: recipient === 'company' ? null : person.id, name: recipient === 'company' ? 'Manager' : person.name, payable: Number(person.payable), amount: '', date: '', note: '' })
  }

  return <section className="remuneration-distribution remuneration-panel" aria-labelledby={`remuneration-${view}-title`}>
    <header className="remuneration-operation-header"><div><p className="expense-step">{operation.label}</p><h2 id={`remuneration-${view}-title`}>{operation.title}</h2><p className="profit-help">{operation.description}</p></div><button type="button" className="cancel-button" disabled={busy} onClick={() => load(false)}>Refresh balances</button></header>
    {error && <div className="investors-alert" role="alert">{error}</div>}

    {!status ? <p role="status">Loading remuneration balances…</p> : <>
      {view === 'percentages' && <>
      <p className="remuneration-saved-split">{status.company_percentage === null ? 'No distribution percentages have been saved yet.' : `Saved split: Manager ${status.company_percentage}% · Facilitators ${status.facilitator_percentage}%`}</p>
      <form className="remuneration-split-form" onSubmit={saveRates}>
        <label>Manager percentage<input type="number" required min="0" max="100" step="0.01" disabled={busy} value={rates.company} onChange={(event) => updateRate('company', event.target.value)} /><span>%</span></label>
        <label>Facilitator pool percentage<input type="number" required min="0" max="100" step="0.01" disabled={busy} value={rates.facilitators} onChange={(event) => updateRate('facilitators', event.target.value)} /><span>%</span></label>
        <button type="submit" className="add-investor-button" disabled={busy}>{busy ? 'Saving…' : 'Save percentages'}</button>
      </form>
      <p className="profit-help">Changing either percentage automatically adjusts the other to total 100%. Both remuneration sources form one pool. The facilitator pool is divided by the current investment balance of linked investors, including withdrawals and posted project profit or loss. Balances are captured when a project is completed, or when the initial percentages are saved for existing earnings. Already allocated shares stay fixed. {status.company_percentage === null ? 'The first save also allocates existing remuneration once.' : 'Changes apply only to future completed projects; existing shares stay fixed.'}</p>
      </>}
      {view === 'overview' && <div className="remuneration-overview"><div><span>Remuneration earned</span><strong>{money(status.earned)}</strong></div><div><span>Unpaid remuneration</span><strong>{money(status.balance)}</strong></div><div><span>Remuneration paid</span><strong>{money(status.paid)}</strong></div></div>}
      {(view === 'overview' || view === 'percentages') && Number(status.unallocated) > 0 && <p className="profit-help">Unallocated remuneration: <strong>{money(status.unallocated)}</strong>. {status.company_percentage === null ? 'Save the initial percentages to allocate this balance.' : 'No linked investment was available for this facilitator pool when it was earned. It remains unallocated.'}</p>}
      {view === 'payments' && <>
      <div className="musharekah-table-wrap"><table className="musharekah-table"><caption className="sr-only">Remuneration shares and amounts available to pay</caption><thead><tr><th scope="col">Recipient</th><th scope="col">Earned share</th><th scope="col">Paid</th><th scope="col">Unpaid balance</th><th scope="col">Payable now</th><th scope="col">Action</th></tr></thead><tbody>
        {[{ ...status.company, name: 'Manager', id: 'company' }, ...status.facilitators].map((person) => <tr key={person.id}><th scope="row">{person.name}</th><td>{money(person.earned)}</td><td>{money(person.paid)}</td><td>{money(person.balance)}</td><td>{money(person.payable)}</td><td><button type="button" className="cancel-button" disabled={busy || Number(person.payable) <= 0} onClick={() => startPayment(person.id === 'company' ? 'company' : 'facilitator', person)}>{person.id === 'company' ? 'Pay Manager' : 'Pay facilitator'}</button></td></tr>)}
      </tbody></table></div>
      <p className="profit-help">Remuneration is separate from cash and investor balances. Payments reduce only the recipient’s unpaid remuneration and this remuneration pool.</p>
      {payment && <form className="investor-form remuneration-withdrawal-form" onSubmit={payRemuneration}>
        <h3>Pay remuneration · {payment.name}</h3><p>Maximum payable: {money(payment.payable)}</p>
        <div className="form-two-col"><label>Amount<input autoFocus required type="number" min="0.01" max={payment.payable} step="0.01" disabled={busy} value={payment.amount} onChange={(event) => setPayment({ ...payment, amount: event.target.value })} /></label><label>Payment date<input required type="date" disabled={busy} value={payment.date} onChange={(event) => setPayment({ ...payment, date: event.target.value })} /></label></div>
        <label className="full-label">Note (optional)<textarea rows="2" disabled={busy} value={payment.note} onChange={(event) => setPayment({ ...payment, note: event.target.value })} /></label>
        {error && <p className="error-message" role="alert">{error}</p>}
        <div className="record-actions"><button type="button" className="cancel-button" disabled={busy} onClick={() => setPayment(null)}>Cancel</button><button type="submit" className="add-investor-button" disabled={busy}>{busy ? 'Saving…' : 'Record payment'}</button></div>
      </form>}
      </>}
      {view === 'history' && <>
      {history.length ? <ul className="installment-history">{history.map((item) => <li key={item.id}><div><strong>{item.recipient === 'company' ? 'Manager' : `${item.facilitators?.first_name || ''} ${item.facilitators?.last_name || ''}`} · {money(item.amount)}</strong><span>{item.withdrawal_date}</span></div>{item.note && <p>{item.note}</p>}</li>)}</ul> : <p className="investment-empty">No remuneration payments recorded.</p>}
      </>}
    </>}
  </section>
}

import { useFeedbackState } from '../lib/feedback'
import { useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'

const money = (value) => Number(value || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

export function SettlementTable({ data }) {
  return <>
    <div className="settlement-summary"><div><span>Project {Number(data.net_result) < 0 ? 'loss' : 'profit'}</span><strong>{money(Math.abs(data.net_result))}</strong></div><div><span>Investor pool {Number(data.investor_pool) < 0 ? 'loss' : 'profit'}</span><strong>{money(Math.abs(data.investor_pool))}</strong></div></div>
    <p className="profit-help">Shares from {data.start_date} through {data.through_date}. Investor amounts use the project’s saved profit and loss settings.</p>
    <div className="musharekah-table-wrap"><table className="musharekah-table"><caption className="sr-only">Investor profit or loss and balance changes</caption><thead><tr><th scope="col">Investor</th><th scope="col">Time-weighted share</th><th scope="col">Profit / loss</th><th scope="col">Balance before</th><th scope="col">Balance after completion</th></tr></thead><tbody>
      {data.rows.map((row) => <tr key={row.id}><th scope="row">{row.name}{!row.can_post && <small className="settlement-row-error">Missing investor or insufficient balance</small>}</th><td>{Number(row.percentage).toFixed(2)}%</td><td className={Number(row.allocation) < 0 ? 'profit-negative' : 'profit-positive'}>{Number(row.allocation) > 0 ? '+' : ''}{money(row.allocation)}</td><td>{row.current_balance === null ? '—' : money(row.current_balance)}</td><td>{row.balance_after === null ? '—' : money(row.balance_after)}</td></tr>)}
    </tbody></table></div>
  </>
}

export default function ProjectSettlement({ project, target, onClose, onSaved }) {
  const dialog = useRef(null)
  const [data, setData] = useState(null)
  const [cashReturn, setCashReturn] = useState(null)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useFeedbackState('error')
  const [, setNotice] = useFeedbackState('success')
  const [done, setDone] = useState(false)
  const completing = target === 'completed'
  const load = useCallback(async () => {
    setLoading(true); setError('')
    const [settlement, cash] = await Promise.all([
      supabase.rpc('calculate_project_settlement', { p_project_id: project.id }),
      supabase.rpc('project_completion_cash', { p_project_id: project.id }),
    ])
    const loadError = settlement.error || cash.error
    if (loadError) { setData(null); setCashReturn(null); setError(loadError.message) }
    else { setData(settlement.data); setCashReturn(Number(cash.data)) }
    setLoading(false)
  }, [project.id, setError])
  useEffect(() => {
    dialog.current.showModal()
    // oxlint-disable-next-line react/set-state-in-effect -- Fetch the server settlement when opening the dialog.
    load()
  }, [load])

  async function confirm() {
    setSaving(true); setError('')
    const { data: saved, error: saveError } = await supabase.rpc('change_project_status', { p_project_id: project.id, p_status: target, p_expected: data })
    if (saveError) setError(saveError.message)
    else { setData(saved); if (saved.cash_return !== undefined) setCashReturn(Number(saved.cash_return)); setDone(true); setNotice(completing ? 'Project completed. Investor balances and cash updated; remuneration saved separately.' : 'Project submitted. Investor shares frozen.'); window.dispatchEvent(new Event('cash-changed')); await onSaved() }
    setSaving(false)
  }

  return <dialog ref={dialog} className="investor-modal settlement-modal" aria-labelledby="settlement-title" onCancel={(event) => { event.preventDefault(); if (!saving) onClose() }}>
    <header className="modal-header"><div><p className="investors-eyebrow">{project.name || project.code_number}</p><h2 id="settlement-title">{done ? (completing ? 'Project completed' : 'Project submitted') : (completing ? 'Complete project' : 'Submit project')}</h2></div><button type="button" className="modal-close" disabled={saving} onClick={onClose} aria-label="Close">×</button></header>
    <div className="settlement-body">
      {error && <div className="investors-alert" role="alert">{error}</div>}
      {loading ? <p role="status">Calculating investor amounts…</p> : data && <>
        <p className="profit-help" role={done ? 'status' : undefined}>{done ? (completing ? 'Investor balances and available cash have been updated. Remuneration has been saved separately on the Remuneration page. These project entries are recorded once and cannot be edited or deleted.' : 'Investor shares are frozen. Balances will change when you complete the project.') : completing ? 'Completing adds each investor’s profit to their balance or deducts their loss. The cash adjustment returns investor-funded non-tax expenses plus investor profit or minus investor loss, less installments already received. Remuneration is credited only to the separate remuneration pool. A negative adjustment deducts amounts allocated outside investor cash. Principal is already included in investor balances. The project’s financial records will then be locked.' : 'Submitting freezes these investor percentages. It does not change investor balances. Expenses and financial settings become read-only. Profit and loss calculations remain available to view.'}</p>
        {completing && cashReturn !== null && <p className="profit-help"><strong>{done ? 'Cash adjustment applied' : 'Cash adjustment on completion'}: {money(cashReturn)}</strong></p>}
        <SettlementTable data={data} />
      </>}
    </div>
    <footer className="modal-actions"><button type="button" className="cancel-button" disabled={saving} onClick={onClose}>{done ? 'Close' : 'Cancel'}</button>{!done && <><button type="button" className="cancel-button" disabled={loading || saving} onClick={load}>Refresh preview</button><button type="button" className="add-investor-button" disabled={loading || saving || !data || (completing && data.rows.some((row) => !row.can_post))} onClick={confirm}>{saving ? 'Saving…' : completing ? 'Complete & update balances' : 'Submit project'}</button></>}</footer>
  </dialog>
}

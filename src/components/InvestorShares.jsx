import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { SettlementTable } from './ProjectSettlement'
import { allocateInvestorPool } from '../lib/investorAllocation'

const money = (value) => Number(value || 0).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

export default function InvestorShares({ projectId, amount }) {
  const [state, setState] = useState({ loading: true })
  const [revision, setRevision] = useState(0)
  useEffect(() => {
    let active = true
    Promise.all([supabase.rpc('project_investor_shares', { p_project_id: projectId }), supabase.rpc('calculate_project_settlement', { p_project_id: projectId })]).then(([shares, settlement]) => {
      if (active) setState({ projectId, data: shares.data, settlement: settlement.data, settlementError: settlement.error?.message, error: shares.error?.message, loading: false })
    })
    const refreshOnFocus = () => setRevision((value) => value + 1)
    window.addEventListener('focus', refreshOnFocus)
    const timer = window.setInterval(refreshOnFocus, 60000)
    return () => { active = false; window.removeEventListener('focus', refreshOnFocus); window.clearInterval(timer) }
  }, [projectId, revision])
  const refresh = () => { setState({ loading: true }); setRevision((value) => value + 1) }
  const data = state.data
  const allocations = state.settlement?.posted_at ? state.settlement.rows : amount === undefined || !data || data.unavailable ? [] : allocateInvestorPool(data, amount)
  const showSettlement = state.settlement && (amount === undefined || state.settlement.posted_at)
  return <section className="profit-panel investor-shares" aria-label="Investor ownership shares">
    <div className="project-doc-heading"><h3>Investor shares</h3><button type="button" className="cancel-button" onClick={refresh}>Refresh shares</button></div>
    {state.loading || state.projectId !== projectId ? <p role="status">Loading investor shares…</p> : state.error ? <p role="alert">Could not load investor shares: {state.error}</p> : data?.unavailable ? <p role="status">{data.unavailable}</p> : <>
      <p className="profit-help">{data.submitted_at ? 'Frozen at submission' : 'Live estimate'} · {data.start_date} through {data.through_date} · {data.days} days. Each day uses the investor’s share of total company investment balances. Start and submission dates count; transactions take effect on their recorded dates.</p>
      <div className="musharekah-table-wrap"><table className="musharekah-table"><caption className="sr-only">Investor balances, ownership and time-weighted shares</caption><thead><tr><th scope="col">Investor</th><th scope="col">{data.submitted_at ? 'Submission balance' : 'Current balance'}</th><th scope="col">{data.submitted_at ? 'Submission share' : 'Current share'}</th><th scope="col">Time-weighted share</th>{amount !== undefined && <th scope="col">{amount < 0 ? 'Loss' : 'Profit'} allocated</th>}</tr></thead><tbody>
        {data.rows.map((row) => <tr key={row.id}><th scope="row">{row.name}</th><td>{money(row.balance)}</td><td>{Number(row.current_percentage).toFixed(2)}%</td><td>{Number(row.weighted_percentage).toFixed(2)}%</td>{amount !== undefined && <td>{money(allocations.find((item) => item.id === row.id)?.allocation)}</td>}</tr>)}
        {Number(data.unallocated_percentage) > 0 && <tr><th scope="row">Unallocated (no invested balance)</th><td>—</td><td>—</td><td>{Number(data.unallocated_percentage).toFixed(2)}%</td>{amount !== undefined && <td>{money(allocations.find((item) => item.id === 'unallocated')?.allocation)}</td>}</tr>}
      </tbody></table></div>
      {amount !== undefined && <p className="profit-help">Investor pool: {money(amount)}. Allocated using each investor’s average daily percentage, with rounding to cents. Project expenses and financial settings still determine the pool amount.</p>}
      {amount === undefined && state.settlementError && <p className="profit-help">Profit and loss unavailable: {state.settlementError}</p>}
      {showSettlement && <><SettlementTable data={state.settlement} />{state.settlement.posted_at && <p className="profit-help">Posted on {state.settlement.posting_date}. Balance columns show the amounts recorded at completion.</p>}</>}
      {!data.rows.length && <p>No investors recorded for this period.</p>}
    </>}
  </section>
}

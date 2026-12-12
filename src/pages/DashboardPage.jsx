import { useEffect, useState } from 'react'
import Sidebar from '../components/Sidebar'
import InvestorsPage from './InvestorsPage'
import PeoplePage from './PeoplePage'
import ProjectsPage from './ProjectsPage'
import ExpensesPage from './ExpensesPage'
import ProfitPage from './ProfitPage'
import RemunerationPage from './RemunerationPage'
import SettingsPage from './SettingsPage'
import { supabase } from '../supabase'

function DashboardPage({ onSignOut }) {
  const [page, setPage] = useState(['projects', 'expenses', 'profit', 'muzaribs', 'partners', 'remuneration', 'settings'].includes(window.location.hash.slice(1)) ? window.location.hash.slice(1) : 'investors')
  useEffect(() => {
    const syncPage = () => setPage(['projects', 'expenses', 'profit', 'muzaribs', 'partners', 'remuneration', 'settings'].includes(window.location.hash.slice(1)) ? window.location.hash.slice(1) : 'investors')
    window.addEventListener('hashchange', syncPage)
    return () => window.removeEventListener('hashchange', syncPage)
  }, [])
  const [cash, setCash] = useState(null)
  const [cashError, setCashError] = useState('')
  useEffect(() => {
    let active = true
    async function refresh() {
      const { data, error } = await supabase.rpc('available_cash')
      if (!active) return
      setCashError(error ? 'Available cash could not be loaded. Refresh to try again.' : '')
      setCash(error ? null : Number(data))
    }
    refresh()
    const timer = window.setInterval(refresh, 30000)
    window.addEventListener('cash-changed', refresh)
    window.addEventListener('focus', refresh)
    return () => {
      active = false
      window.clearInterval(timer)
      window.removeEventListener('cash-changed', refresh)
      window.removeEventListener('focus', refresh)
    }
  }, [])
  function navigate(nextPage) {
    window.location.hash = nextPage
    setPage(nextPage)
  }
  return (
    <main className="dashboard-layout">
      <Sidebar onSignOut={onSignOut} page={page} onNavigate={navigate} />
      <div className="dashboard-content">
        {cashError && <div className="investors-alert" role="alert">{cashError}</div>}
        {cash !== null && cash < 5000 && <div className="investors-alert cash-warning" role="alert"><strong><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M12 3 2 21h20L12 3Z" /><path d="M12 9v5m0 3v1" /></svg> {cash <= 0 ? 'No cash available' : 'Low cash warning'}</strong><span>Existing cash: {cash.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}. {cash <= 0 ? 'Add funds before recording expenses or withdrawals.' : 'Available cash is below 5,000.'}</span></div>}
        {['partners', 'muzaribs'].includes(page) ? <PeoplePage kind={page} onNavigate={navigate} /> : page === 'settings' ? <SettingsPage /> : page === 'remuneration' ? <RemunerationPage /> : page === 'projects' ? <ProjectsPage /> : page === 'expenses' ? <ExpensesPage cash={cash} /> : page === 'profit' ? <ProfitPage /> : <InvestorsPage cash={cash} />}
      </div>
    </main>
  )
}

export default DashboardPage

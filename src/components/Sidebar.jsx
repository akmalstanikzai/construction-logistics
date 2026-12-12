import BrandMark from './BrandMark'

function Sidebar({ onSignOut, page, onNavigate }) {
  return (
    <aside className="dashboard-sidebar">
      <div className="dashboard-brand brand">
        <BrandMark />
        <span>ASMA AFGHAN</span>
      </div>
      <p className="sidebar-section-label">WORKSPACE</p>
      <nav className="sidebar-nav" aria-label="Main navigation">
        <a className={`sidebar-link ${page === 'investors' ? 'active' : ''}`} href="#investors" aria-label="Investors" aria-current={page === 'investors' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('investors') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 19.5V8.7L12 4l8 4.7v10.8M8.5 19.5v-6h7v6M2.8 9.2 12 3.8l9.2 5.4" /></svg>
          <span>Investors</span>
        </a>
        <a className={`sidebar-link ${['muzaribs', 'partners'].includes(page) ? 'active' : ''}`} href="#muzaribs" aria-label="Muzaribs & Partners" aria-current={['muzaribs', 'partners'].includes(page) ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('muzaribs') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3a4 4 0 1 0 0 8 4 4 0 0 0 0-8ZM4 21v-2a8 8 0 0 1 16 0v2H4Z" /></svg>
          <span>Muzaribs & Partners</span>
        </a>
        <a className={`sidebar-link ${page === 'remuneration' ? 'active' : ''}`} href="#remuneration" aria-label="Remuneration" aria-current={page === 'remuneration' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('remuneration') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 6h16v14H4zM8 6V3h8v3M8 11h8M8 15h4M16 14v4m-2-2h4" /></svg>
          <span>Remuneration</span>
        </a>
        <a className={`sidebar-link ${page === 'projects' ? 'active' : ''}`} href="#projects" aria-label="Projects" aria-current={page === 'projects' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('projects') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 7h18v13H3zM7 7V4h10v3M7 12h10M7 16h7" /></svg>
          <span>Projects</span>
        </a>
        <a className={`sidebar-link ${page === 'expenses' ? 'active' : ''}`} href="#expenses" aria-label="Expenses" aria-current={page === 'expenses' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('expenses') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 5h16v14H4zM8 9h8M8 13h8M8 17h5" /></svg>
          <span>Expenses</span>
        </a>
        <a className={`sidebar-link ${page === 'profit' ? 'active' : ''}`} href="#profit" aria-label="Profit and loss" aria-current={page === 'profit' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('profit') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 19h16M6 15l4-4 3 2 5-7M18 6h-4m4 0v4" /></svg>
          <span>Profit & loss</span>
        </a>
        <a className={`sidebar-link ${page === 'settings' ? 'active' : ''}`} href="#settings" aria-label="Settings" aria-current={page === 'settings' ? 'page' : undefined} onClick={(event) => { event.preventDefault(); onNavigate('settings') }}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M4 17h16M8 4v6M16 14v6" /></svg>
          <span>Settings</span>
        </a>
      </nav>
      <button className="sidebar-sign-out" onClick={onSignOut} aria-label="Sign out">
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M10 17l5-5-5-5M15 12H3m9-8h7a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-7" /></svg>
        <span>Sign out</span>
      </button>
    </aside>
  )
}

export default Sidebar

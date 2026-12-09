import { useCallback, useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { FeedbackContext } from '../lib/feedback'
import './FeedbackProvider.css'

function Notification({ item, dismiss }) {
  const [paused, setPaused] = useState(false)
  useEffect(() => {
    if (item.type === 'error' || paused) return undefined
    const timer = window.setTimeout(() => dismiss(item.id), 5000)
    return () => window.clearTimeout(timer)
  }, [item.id, item.type, paused, dismiss])

  return <div className={`feedback-toast feedback-${item.type}`}
    onMouseEnter={() => setPaused(true)} onMouseLeave={() => setPaused(false)}
    onFocus={() => setPaused(true)} onBlur={event => { if (!event.currentTarget.contains(event.relatedTarget)) setPaused(false) }}>
    <span className="feedback-icon" aria-hidden="true">{item.type === 'success' ? '✓' : '!'}</span>
    <div className="feedback-copy" role={item.type === 'error' ? 'alert' : 'status'} aria-atomic="true">
      <strong>{item.type === 'success' ? 'Success' : 'Something went wrong'}</strong>
      <p>{item.message}</p>
    </div>
    <button type="button" className="feedback-close" aria-label="Dismiss notification" onClick={() => dismiss(item.id)}>×</button>
  </div>
}

export default function FeedbackProvider({ children }) {
  const [items, setItems] = useState([])
  const sequence = useRef(0)
  const container = useRef(null)
  const [portalHost] = useState(() => document.createElement('div'))
  const notify = useCallback((message, type = 'success') => {
    const item = { id: ++sequence.current, message: String(message), type }
    setItems(current => current.some(existing => existing.message === item.message && existing.type === type)
      ? current : [...current, item])
  }, [])
  const dismiss = useCallback(id => setItems(current => current.filter(item => item.id !== id)), [])

  useEffect(() => {
    // Keep the portal inside the active native dialog: content outside a
    // modal is inert, even when a popover paints above it.
    const element = container.current
    function position() {
      const dialogs = [...document.querySelectorAll('dialog[open]')]
      const parent = dialogs.at(-1) || document.body
      if (portalHost.parentElement !== parent) parent.appendChild(portalHost)
      if (items.length && element.showPopover && !element.matches(':popover-open')) element.showPopover()
      else if (!items.length && element.hidePopover) element.hidePopover()
    }
    position()
    const observer = new MutationObserver(position)
    observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['open'] })
    return () => observer.disconnect()
  }, [items, portalHost])
  useEffect(() => () => portalHost.remove(), [portalHost])

  return <FeedbackContext.Provider value={notify}>
    {children}
    {createPortal(<div ref={container} popover="manual" className="feedback-stack" aria-label="Notifications">
      {items.map(item => <Notification key={item.id} item={item} dismiss={dismiss} />)}
    </div>, portalHost)}
  </FeedbackContext.Provider>
}

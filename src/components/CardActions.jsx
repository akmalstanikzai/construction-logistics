import './CardActions.css'

export default function CardActions({ children }) {
  return <div className="card-actions" role="group" aria-label="Card actions">{children}</div>
}

export function CardActionGroup({ label, children }) {
  return <div className="card-action-group" role="group" aria-label={label}>
    <span className="card-action-label" aria-hidden="true">{label}</span>
    <div className="card-action-buttons">{children}</div>
  </div>
}


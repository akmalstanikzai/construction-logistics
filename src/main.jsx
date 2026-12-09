import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import FeedbackProvider from './components/FeedbackProvider.jsx'
import ConfirmationProvider from './components/ConfirmationProvider.jsx'

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <ConfirmationProvider><FeedbackProvider><App /></FeedbackProvider></ConfirmationProvider>
  </StrictMode>,
)

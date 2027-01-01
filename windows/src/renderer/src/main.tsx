import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import type { MunshiApi } from '../../shared'
import { MainWindow } from './MainWindow'
import { Pill } from './Pill'
import './style.css'

declare global {
  interface Window {
    munshi: MunshiApi
  }
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>{location.hash === '#pill' ? <Pill /> : <MainWindow />}</StrictMode>,
)

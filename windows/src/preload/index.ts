import { contextBridge, ipcRenderer, type IpcRendererEvent } from 'electron'
import type { MunshiApi, PillState } from '../shared'

function listen<T>(channel: string, listener: (value: T) => void): () => void {
  const handler = (_event: IpcRendererEvent, value: T): void => listener(value)
  ipcRenderer.on(channel, handler)
  return () => ipcRenderer.off(channel, handler)
}

const api: MunshiApi = {
  getState: () => ipcRenderer.invoke('get-state'),
  onState: (listener) => listen('state', listener),
  onPill: (listener) => {
    const stop = listen<{ state?: PillState; maxHeight: number }>('pill', (card) => {
      listener(card)
      ipcRenderer.send('pill-shown')
    })
    ipcRenderer.send('pill-ready')
    return stop
  },
  download: (id) => ipcRenderer.send('download', id),
  cancelDownload: () => ipcRenderer.send('cancel-download'),
  useModel: (id) => ipcRenderer.send('use-model', id),
  setStartWithWindows: (on) => ipcRenderer.send('start-with-windows', on),
  setAskBeforeInserting: (on) => ipcRenderer.send('ask-before-inserting', on),
  setShowShortcuts: (on) => ipcRenderer.send('show-shortcuts', on),
  chooseTone: (tone) => ipcRenderer.send('choose-tone', tone),
  insert: () => ipcRenderer.send('insert'),
  discard: () => ipcRenderer.send('discard'),
  setCardHeight: (height) => ipcRenderer.send('card-height', height),
  startDragging: () => ipcRenderer.send('start-dragging'),
  drag: () => ipcRenderer.send('drag'),
  stopDragging: () => ipcRenderer.send('stop-dragging'),
  closeWindow: () => ipcRenderer.send('close-window'),
}

contextBridge.exposeInMainWorld('munshi', api)

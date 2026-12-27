import {
  detectMultipleImportMapSupport,
  importModule,
  preloadShim,
} from 'remix/multiple-import-maps-polyfill'
import { run } from 'remix/component'

const app = run({
  async loadModule(moduleUrl, exportName) {
    let mod = await importModule(moduleUrl)
    let Component = mod[exportName]
    if (typeof Component !== 'function') {
      throw new Error(`Unknown component: ${moduleUrl}#${exportName}`)
    }
    return Component
  },
  async processClientEntryPreloads(preloads) {
    if (await detectMultipleImportMapSupport()) return preloads

    preloadShim(preloads)
    return []
  },
})

if (import.meta.hot) {
  import.meta.hot.on('server:update', async () => {
    try {
      await app.ready()
      await app.frames.top.reload()
    } catch (error) {
      console.error('Error reloading top frame on server update', error)
    }
  })
}

// Remix 3.5.0 intercepts same-origin POST forms via the Navigation API and morphs
// the DOM in place while preserving live `open` state on reused <dialog>/<details>.
// Close modal dialogs and direct-parent <details> action pop-outs when a valid POST
// form submits (HTML5 validation runs before `submit`, so invalid forms stay open).
document.addEventListener('submit', (event) => {
  if (event.defaultPrevented) return
  let form = event.target
  if (!(form instanceof HTMLFormElement)) return
  if (form.method.toLowerCase() !== 'post') return

  let dialog = form.closest('dialog')
  if (dialog?.open) {
    dialog.close()
    return
  }

  let parent = form.parentElement
  if (parent instanceof HTMLDetailsElement && parent.open) {
    parent.open = false
  }
})

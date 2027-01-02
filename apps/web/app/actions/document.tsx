import type { Handle, RemixNode } from 'remix/component'
import { css } from 'remix/component'
import { ImportMap } from 'remix/component/server'

import { scriptEntry } from '../assets.ts'
import { getCurrentDegradedBanner } from '../lib/load.ts'
import { DegradedBanner } from './components/degraded-banner.tsx'

export interface DocumentProps {
  children?: RemixNode
  head?: RemixNode
  title?: string
}

const DEFAULT_TITLE = 'MMS'
const htmlStyle = css({
  colorScheme: 'light dark',
  backgroundColor: '#f2f5f9',
  scrollbarColor: '#8d9baa #e6ecf2',
  '@media (prefers-color-scheme: dark)': {
    backgroundColor: '#0b1118',
    scrollbarColor: '#4c5e73 #121b26',
  },
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
  },
})
const bodyStyle = css({
  margin: 0,
  minHeight: '100dvh',
  backgroundImage:
    'radial-gradient(60rem 26rem at 8% -4%, rgba(12, 93, 168, 0.08), transparent 62%), radial-gradient(50rem 24rem at 92% -2%, rgba(14, 124, 134, 0.07), transparent 58%)',
  backgroundRepeat: 'no-repeat',
  '@media (prefers-color-scheme: dark)': {
    backgroundImage:
      'radial-gradient(64rem 28rem at 8% -4%, rgba(56, 139, 253, 0.13), transparent 62%), radial-gradient(52rem 26rem at 92% -2%, rgba(56, 178, 190, 0.1), transparent 58%)',
  },
  '@media (forced-colors: active)': {
    backgroundImage: 'none',
  },
})

export function Document(handle: Handle<DocumentProps>) {
  return () => {
    let { children, head, title = DEFAULT_TITLE } = handle.props
    let { href, importMap, preloads } = scriptEntry
    let degradedBanner = getCurrentDegradedBanner()

    return (
      <html lang="en" mix={htmlStyle}>
        <head>
          <meta charSet="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <meta name="color-scheme" content="light dark" />
          <link rel="icon" type="image/svg+xml" href="/favicon.svg" />
          <title>{title}</title>
          {head}
          <ImportMap value={importMap} />
          {preloads.map((preloadHref) => (
            <link key={preloadHref} rel="modulepreload" href={preloadHref} />
          ))}
          <script type="module" src={href}></script>
        </head>
        <body mix={bodyStyle}>
          {degradedBanner ? <DegradedBanner message={degradedBanner} /> : null}
          {children}
        </body>
      </html>
    )
  }
}


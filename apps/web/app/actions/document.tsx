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
  backgroundColor: '#f3f6fa',
  '@media (prefers-color-scheme: dark)': {
    backgroundColor: '#11161d',
  },
})
const bodyStyle = css({ margin: 0, minHeight: '100vh' })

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


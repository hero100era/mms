import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { handleFinalize } from './handlers-finalize.ts'
import { handlePrepare, handleQuarantine } from './handlers-lifecycle.ts'
import { handleDocumentDownload, handlePromote, handleScan } from './handlers-operations.ts'

export default createController(routes.uploads, {
  actions: {
    prepare: handlePrepare,
    quarantine: handleQuarantine,
    finalize: handleFinalize,
    promote: handlePromote,
    scan: handleScan,
    documentDownload: handleDocumentDownload,
  },
})

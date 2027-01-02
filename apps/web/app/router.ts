import { createRouter, type Middleware, type RouterContext } from 'remix/router'
import { cop } from 'remix/middleware/cop'
import { csrf } from 'remix/middleware/csrf'
import { formData } from 'remix/middleware/form-data'
import { logger } from 'remix/middleware/logger'
import { render } from 'remix/middleware/render'
import { session } from 'remix/middleware/session'
import { staticFiles } from 'remix/middleware/static'

import rootController from './actions/controller.tsx'
import sessionController from './actions/session/controller.tsx'
import identityController from './actions/identity/controller.tsx'
import authController from './actions/auth/controller.tsx'
import mfaController from './actions/mfa/controller.tsx'
import breakGlassController from './actions/break-glass/controller.tsx'
import adminController from './actions/admin/controller.tsx'
import adminProposalsController from './actions/admin/proposals/controller.tsx'
import adminExternalUsersController from './actions/admin/external-users/controller.tsx'
import adminOrganizationsController from './actions/admin/organizations/controller.tsx'
import adminOrgUnitsController from './actions/admin/org-units/controller.tsx'
import adminFlagDelegationsController from './actions/admin/flag-delegations/controller.tsx'
import { adminAdmissionRulesController } from './actions/admin/admission-rules/controller.tsx'
import { adminApplicabilityRulesController } from './actions/admin/applicability-rules/controller.tsx'
import adminRetroactiveRequirementsController from './actions/admin/retroactive-requirements/controller.tsx'
import flagOperationsController from './actions/flag-operations/controller.tsx'
import adminQualificationsController from './actions/admin/qualifications/controller.tsx'
import adminTrainingCatalogController from './actions/admin/training-catalog/controller.tsx'
import adminClassNotationsController from './actions/admin/class-notations/controller.tsx'
import trainingController from './actions/training/controller.tsx'
import orgChartController from './actions/org-chart/controller.tsx'
import companyController from './actions/company/controller.tsx'
import uploadsController from './actions/uploads/controller.tsx'
import requestsController from './actions/requests/controller.tsx'
import triageController from './actions/triage/controller.tsx'
import jobsController from './actions/jobs/controller.tsx'
import {
  auditsController,
  msjobsController,
  newbuildingsController,
  surveysController,
  testingController,
} from './actions/jobs/stream-controller.tsx'
import shipsController from './actions/ships/controller.tsx'
import planApprovalController from './actions/plan-approval/controller.tsx'
import adminBreakdownTemplatesController from './actions/admin/breakdown-templates/controller.tsx'
import shipBreakdownController from './actions/ship-breakdown/controller.tsx'
import jobReportsController from './actions/jobs/report/controller.tsx'
import adminChecklistTemplatesController from './actions/admin/checklist-templates/controller.tsx'
import adminCertificateTemplatesController from './actions/admin/certificate-templates/controller.tsx'
import verifyController from './actions/verify/controller.tsx'
import staffController from './actions/staff/controller.tsx'
import { assets } from './assets.ts'
import { assertDevAuthAllowed } from './auth/dev-stub.ts'
import { sessionCookie, sessionStorage } from './auth/session-cookie.ts'
import { isQuarantineUpload } from './csrf-exemption.ts'
import { ValidationError } from './actions/validation.ts'
import { actionProblemResponse, isJsonOrProblemRequest, persistRolledBackAuthzDenial } from './actions/errors.ts'
import { getRequestId } from './actions/context.ts'
import { pgrst } from './middleware/pgrst.ts'
import { requireBreakGlass } from './middleware/require-break-glass.ts'
import { requireMfa } from './middleware/require-mfa.ts'
import { requestContext } from './middleware/request-context.ts'
import { contentSecurityPolicy, securityHeaders } from './middleware/security-headers.ts'
import { sessionAuth } from './middleware/session-auth.ts'
import { bodyLimits, MAX_FORM_BODY_BYTES } from './middleware/body-limits.ts'
import { routes } from './routes.ts'
import { logError } from './logger.ts'
import { log } from './logger.ts'

assertDevAuthAllowed()

/**
 * Returns true when an error is the exact abort reason emitted for the inbound
 * request lifecycle (client disconnected or aborted before the response finished).
 */
function isClientRequestAbort(request: Request | undefined, err: unknown): boolean {
  let signal = request?.signal
  if (!signal?.aborted) return false
  return err !== undefined && err === signal.reason
}

/**
 * Records an unexpected failure server-side. The response the caller receives stays
 * generic (see the router catch below); this is the copy that keeps the stack trace,
 * correlated to the request by the id the request-context middleware minted.
 */
function logUnexpectedError(context: AppContext, err: unknown): void {
  logError('unhandled_request_error', err, {
    requestId: getRequestId(context) ?? 'unknown',
    method: context.request?.method,
    pathname: context.url?.pathname,
  })
}

export const router = createRouter({
  middleware: [
    requestContext(),
    logger({
      format: '%method %pathname %status %duration',
      log: (message) => {
        log('info', 'http_request', {
          message: message.replace(/(\/(?:reset-password|invite)\/)[^\s?#]+/g, '$1[redacted]'),
        })
      },
    }),
    securityHeaders(),
    contentSecurityPolicy(),
    staticFiles('./public', { index: false }),
    // Module requests must not create a database session or mint a JWT. A page preloads
    // dozens of them, so letting this fall through `session`/`pgrst` would add one DB
    // round-trip and one signature per module. Serve them here, after request context
    // and security headers but before any session-aware middleware.
    async (context, next) => {
      if (context.url.pathname.startsWith('/assets/')) {
        return (await assets.fetch(context.request)) ?? new Response('Not Found', { status: 404 })
      }
      return next()
    },
    async (context, next) => {
      try {
        return await next()
      } catch (err) {
        if (err instanceof Response) {
          if (!err.headers.has('Cache-Control') && !context.url.pathname.startsWith('/assets') && context.url.pathname !== '/.well-known/jwks.json') {
            err.headers.set('Cache-Control', 'no-store')
          }
          return err
        }
        if (err instanceof ValidationError) {
          if (isJsonOrProblemRequest(context.request)) {
            return actionProblemResponse(context, err)
          }
          return new Response(err.message, {
            status: 422,
            headers: {
              'Content-Type': 'text/plain; charset=utf-8',
              'Cache-Control': 'no-store',
            },
          })
        }
        // Let @remix-run/node-fetch-server suppress client disconnects cleanly
        // instead of recording them as unexpected 500s.
        if (isClientRequestAbort(context.request, err)) {
          throw err
        }
        // Only unexpected failures reach this branch. The response stays generic,
        // but the failure is the one thing the server has to record: without this
        // the stack trace of a 500 is lost entirely (the request log carries only
        // method/path/status).
        persistRolledBackAuthzDenial(context, err)
        logUnexpectedError(context, err)
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, err)
        }
        return new Response('Internal Server Error', {
          status: 500,
          headers: {
            'Content-Type': 'text/plain; charset=utf-8',
            'Cache-Control': 'no-store',
          },
        })
      }
    },
    cop(),
    session(sessionCookie, sessionStorage),
    bodyLimits(),
    (() => {
      let defaultFormData = formData({ maxParts: 1000, maxTotalSize: MAX_FORM_BODY_BYTES, maxFiles: 0 })
      let templateUploadFormData = formData({
        maxParts: 1000,
        maxTotalSize: MAX_FORM_BODY_BYTES,
        maxFiles: 1,
        maxFileSize: MAX_FORM_BODY_BYTES,
      })
      let templateUpsertPath = routes.admin.certificateTemplates.upsert.href()
      let mw: Middleware = (context, next) => {
        if (context.request.method === 'POST' && context.url.pathname === templateUpsertPath) {
          return templateUploadFormData(context, next)
        }
        return defaultFormData(context, next)
      }
      return mw
    })(),
    (() => {
      let defaultCsrf = csrf()
      let mw: Middleware = (context, next) => {
        // The quarantine upload is the ONLY leaf served without a CSRF token: the
        // browser PUTs directly to storage through a write-only SAS; there is no form
        // and no session to bind a token to. The predicate below derives from the
        // declared route, never from a hand-written prefix.
        if (isQuarantineUpload(context.url, context.request.method)) {
          return next()
        }
        return defaultCsrf(context, next)
      }
      return mw
    })(),
    render({ assets }),
    sessionAuth(),
    requireMfa(),
    requireBreakGlass(),
    pgrst(),
  ],
})

export type AppContext = RouterContext<typeof router>

declare module 'remix' {
  interface RouterTypes {
    context: AppContext
  }
}

router.map(routes, rootController)
router.map(routes.session, sessionController)
router.map(routes.identity, identityController)
router.map(routes.auth, authController)
router.map(routes.mfa, mfaController)
router.map(routes.breakGlass, breakGlassController)
router.map(routes.admin, adminController)
router.map(routes.admin.proposals, adminProposalsController)
router.map(routes.admin.externalUsers, adminExternalUsersController)
router.map(routes.admin.organizations, adminOrganizationsController)
router.map(routes.admin.orgUnits, adminOrgUnitsController)
router.map(routes.admin.flagDelegations, adminFlagDelegationsController)
router.map(routes.admin.admissionRules, adminAdmissionRulesController)
router.map(routes.admin.applicabilityRules, adminApplicabilityRulesController)
router.map(routes.admin.retroactiveRequirements, adminRetroactiveRequirementsController)
router.map(routes.flagOperations, flagOperationsController)
router.map(routes.admin.qualifications, adminQualificationsController)
router.map(routes.admin.trainingCatalog, adminTrainingCatalogController)
router.map(routes.admin.classNotations, adminClassNotationsController)
router.map(routes.training, trainingController)
router.map(routes.orgChart, orgChartController)
router.map(routes.company, companyController)
router.map(routes.uploads, uploadsController)
router.map(routes.requests, requestsController)
router.map(routes.triage, triageController)
router.map(routes.jobs, jobsController)
router.map(routes.surveys, surveysController)
router.map(routes.audits, auditsController)
router.map(routes.testing, testingController)
router.map(routes.newbuildings, newbuildingsController)
router.map(routes.msjobs, msjobsController)
router.map(routes.ships, shipsController)
router.map(routes.planApproval, planApprovalController)
router.map(routes.admin.breakdownTemplates, adminBreakdownTemplatesController)
router.map(routes.shipBreakdown, shipBreakdownController)
router.map(routes.jobReports, jobReportsController)
router.map(routes.admin.checklistTemplates, adminChecklistTemplatesController)
router.map(routes.admin.certificateTemplates, adminCertificateTemplatesController)
router.map(routes.verify, verifyController)
router.map(routes.staff, staffController)

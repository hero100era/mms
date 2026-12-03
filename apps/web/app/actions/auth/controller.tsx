import { createController, type RequestContext } from 'remix/router'
import { routes } from '../../routes.ts'
import { startExternalAuth } from 'remix/auth'
import { handleOAuthCallback } from '../helpers.tsx'
import { actionProblemResponse, isJsonOrProblemRequest } from '../errors.ts'
import { resolveOAuthProvider, type SupportedOAuthProvider } from './oauth-helpers.ts'

async function startOAuth(context: RequestContext<any, any>, provider: SupportedOAuthProvider): Promise<Response> {
  let resolved = resolveOAuthProvider(context, provider)
  if ('errorResponse' in resolved) {
    return resolved.errorResponse
  }
  return startExternalAuth(resolved.providerInstance, context, {
    returnTo: context.url?.searchParams.get('returnTo') ?? null,
  })
}

async function completeOAuthCallback(context: RequestContext<any, any>, provider: SupportedOAuthProvider): Promise<Response> {
  let resolved = resolveOAuthProvider(context, provider)
  if ('errorResponse' in resolved) {
    return resolved.errorResponse
  }
  try {
    return await handleOAuthCallback(context, provider, resolved.providerInstance)
  } catch (err) {
    if (isJsonOrProblemRequest(context.request)) {
      return actionProblemResponse(context, err, {
        status: 401,
        title: 'Unauthorized',
        detail: 'Sign-in failed',
        code: 'UNAUTHORIZED',
      })
    }
    return new Response('Sign-in failed', { status: 401 })
  }
}

export default createController(routes.auth, {
  actions: {
    start: (context) => startOAuth(context, 'microsoft'),
    callback: (context) => completeOAuthCallback(context, 'microsoft'),
    googleStart: (context) => startOAuth(context, 'google'),
    googleCallback: (context) => completeOAuthCallback(context, 'google'),
  },
})

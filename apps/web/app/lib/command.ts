import { redirect } from 'remix/response/redirect'
import type { PgrstClient } from '@mms/pgrst-client'

import type { CapabilityCode } from '../auth/capabilities.ts'
import type { AnyRequestContext } from '../actions/context.ts'
import { getPgrst, requireCapability, requireRole } from '../actions/context.ts'
import {
  isJsonOrProblemRequest,
  mutationProtocolResponse,
  safeActionError,
} from '../actions/errors.ts'
import { safeReturnTo } from '../actions/utils.ts'
import { optionalText, ValidationError } from '../actions/validation.ts'

/**
 * Declarative specification for standard single-RPC form/JSON mutations.
 * Use `defineCommand` or `runMutation` for new straightforward mutations; keep
 * explicit controller handlers only for multi-branch workflows (e.g., file uploads,
 * PDF streaming, or chained multi-step transactions).
 */
export interface CommandSpec<P, C extends AnyRequestContext = AnyRequestContext> {
  /** Allowed role list (use capability when an iam.capability code exists). */
  roles?: readonly string[]
  /** Single-source capability code from auth/capabilities.ts. */
  capability?: CapabilityCode
  /** Parse FormData + route params. Throw ValidationError for bad input. */
  parse: (form: FormData, context: C) => P | Promise<P>
  /** Perform the RPC(s). Return value (or object with id) is echoed as `id` for JSON callers. */
  run: (client: PgrstClient, input: P, context: C) => Promise<unknown>
  /** Redirect target on success for HTML callers. `return_to` (safeReturnTo) wins when present. */
  successHref: (input: P, context: C, result: unknown) => string
  /** Redirect target on failure for HTML callers (with ?error=...). Defaults to successHref or '/'. */
  failureHref?: (input: P | undefined, context: C) => string
  /** Optional flash message appended as ?message=... on HTML redirect and returned in JSON body. */
  successMessage?: string
  /** Generic user-facing failure message when an unexpected error occurs. */
  failureMessage: string
}

function appendQueryParam(href: string, key: string, value: string): string {
  let hashIdx = href.indexOf('#')
  let base = hashIdx >= 0 ? href.slice(0, hashIdx) : href
  let hash = hashIdx >= 0 ? href.slice(hashIdx) : ''
  let sep = base.includes('?') ? '&' : '?'
  return `${base}${sep}${encodeURIComponent(key)}=${encodeURIComponent(value)}${hash}`
}

function firstValidationMessage(err: ValidationError): string {
  let values = Object.values(err.fields)
  return values.length > 0 ? values[0]! : err.message
}

function resolveFailureHref<P, C extends AnyRequestContext>(
  spec: CommandSpec<P, C>,
  form: FormData | undefined,
  input: P | undefined,
  context: C,
): string {
  let fallback = spec.failureHref
    ? spec.failureHref(input, context)
    : input !== undefined
      ? spec.successHref(input, context, undefined)
      : '/'
  return safeReturnTo(form ? optionalText(form, 'return_to') : null, fallback)
}

export function defineCommand<P, C extends AnyRequestContext = AnyRequestContext>(
  spec: CommandSpec<P, C>,
): (context: C) => Promise<Response> {
  if ((spec.roles && spec.capability) || (!spec.roles && !spec.capability)) {
    throw new Error('defineCommand requires exactly one of `roles` or `capability`')
  }

  return async function executeCommand(context: C): Promise<Response> {
    if (spec.capability) {
      requireCapability(context, spec.capability)
    } else if (spec.roles) {
      requireRole(context, spec.roles)
    }

    let form = (await (context as { get: (key: unknown) => Promise<unknown> }).get(FormData)) as FormData
    let input: P | undefined

    try {
      input = await spec.parse(form, context)
    } catch (error: unknown) {
      let protocol = mutationProtocolResponse(context, error)
      if (protocol) return protocol
      let message =
        error instanceof ValidationError
          ? firstValidationMessage(error)
          : safeActionError(error, spec.failureMessage)
      let href = resolveFailureHref(spec, form, input, context)
      return redirect(appendQueryParam(href, 'error', message))
    }

    let client = getPgrst(context)

    try {
      let result = await spec.run(client, input, context)
      if (isJsonOrProblemRequest(context.request)) {
        let id =
          result && typeof result === 'object' && 'id' in result
            ? (result as { id: unknown }).id
            : result ?? null
        return Response.json(
          { id, ...(spec.successMessage ? { message: spec.successMessage } : {}) },
          { status: 200, headers: { 'Cache-Control': 'no-store' } },
        )
      }
      let target = safeReturnTo(optionalText(form, 'return_to'), spec.successHref(input, context, result))
      if (spec.successMessage) {
        target = appendQueryParam(target, 'message', spec.successMessage)
      }
      return redirect(target)
    } catch (error: unknown) {
      let protocol = mutationProtocolResponse(context, error)
      if (protocol) return protocol
      let message =
        error instanceof ValidationError
          ? firstValidationMessage(error)
          : safeActionError(error, spec.failureMessage)
      let href = resolveFailureHref(spec, form, input, context)
      return redirect(appendQueryParam(href, 'error', message))
    }
  }
}

export interface RunMutationOptions<T> {
  context: AnyRequestContext
  successMessage: string
  failureMessage: string
  fn: () => Promise<T>
  redirectOnSuccess: (result: T) => Response
  redirectOnError: (errorMessage: string) => Response
  jsonPayload?: (result: T) => Record<string, unknown>
}

export async function runMutation<T>(opts: RunMutationOptions<T>): Promise<Response> {
  try {
    let data = await opts.fn()
    if (isJsonOrProblemRequest(opts.context.request)) {
      let body = opts.jsonPayload
        ? opts.jsonPayload(data)
        : { id: data, message: opts.successMessage }
      return Response.json(body, { status: 200, headers: { 'Cache-Control': 'no-store' } })
    }
    return opts.redirectOnSuccess(data)
  } catch (err) {
    let protocol = mutationProtocolResponse(opts.context, err)
    if (protocol) return protocol
    let msg =
      err instanceof ValidationError
        ? firstValidationMessage(err)
        : safeActionError(err, opts.failureMessage)
    return opts.redirectOnError(msg)
  }
}

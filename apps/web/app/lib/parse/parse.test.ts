import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { parseEnumParam } from './tab.ts'
import { optionalNumber, ValidationError } from '../../actions/validation.ts'

describe('parseEnumParam (P1-T5)', () => {
  it('returns matched enum value or fallback', () => {
    const tabs = ['notations', 'compatibility', 'rendering'] as const
    assert.equal(parseEnumParam('compatibility', tabs, 'notations'), 'compatibility')
    assert.equal(parseEnumParam('unknown', tabs, 'notations'), 'notations')
    assert.equal(parseEnumParam(null, tabs, 'notations'), 'notations')
  })
})

describe('optionalNumber (P1-T5)', () => {
  it('parses numbers from string or FormData and validates bounds/integer constraints', () => {
    assert.equal(optionalNumber(null, 'gt'), null)
    assert.equal(optionalNumber('   ', 'gt'), null)
    assert.equal(optionalNumber('12.5', 'gt'), 12.5)

    let fd = new FormData()
    fd.set('weight', '42')
    assert.equal(optionalNumber(fd, 'weight', { min: 1, max: 100, integer: true }), 42)

    assert.throws(() => optionalNumber('abc', 'gt'), ValidationError)
    assert.throws(() => optionalNumber('12.5', 'count', { integer: true }), ValidationError)
    assert.throws(() => optionalNumber('-1', 'count', { min: 0 }), ValidationError)
    assert.throws(() => optionalNumber('101', 'count', { max: 100 }), ValidationError)
  })
})

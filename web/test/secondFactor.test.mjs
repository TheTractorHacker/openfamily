import { test } from 'node:test'
import assert from 'node:assert/strict'
import { asksForCode, codeField, codeMessage } from '../src/lib/secondFactor.ts'

test('the code field appears only when the server asks for a code', () => {
  assert.equal(asksForCode(401, 'invalid totp code'), true)
  assert.equal(asksForCode(400, 'totp_code is required'), true)
  assert.equal(asksForCode(400, 'invalid verification code'), true)
  assert.equal(asksForCode(401, 'invalid credentials'), false)
  assert.equal(asksForCode(400, 'password is incorrect'), false)
  assert.equal(asksForCode(429, 'too many requests'), false)
})

test('authenticator and recovery codes are both sent; nothing is sent when empty', () => {
  assert.deepEqual(codeField('123456'), { totp_code: '123456' })
  assert.deepEqual(codeField(' 123 456 '), { totp_code: '123456' })
  assert.deepEqual(codeField(' ABCDE-FGHJK '), { totp_code: 'ABCDE-FGHJK' })
  assert.deepEqual(codeField('   '), {})
  assert.deepEqual(codeField(undefined), {})
})

test('a first request for the code does not read as a wrong code', () => {
  assert.doesNotMatch(codeMessage(false), /not accepted/)
  assert.match(codeMessage(true), /not accepted/)
})

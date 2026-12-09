import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { test } from 'node:test';

import * as otp from '../entry/src/main/ets/core/Otp.ets';
import * as migration from '../entry/src/main/ets/core/GoogleMigration.ets';
import { parseBackupAccounts } from '../entry/src/main/ets/core/Backup.ets';

const sign = async (algorithm, key, message) =>
  createHmac(algorithm, key).update(message).digest();

const vectors = [
  [59, ['94287082', '46119246', '90693936']],
  [1111111109, ['07081804', '68084774', '25091201']],
  [1111111111, ['14050471', '67062674', '99943326']],
  [1234567890, ['89005924', '91819424', '93441116']],
  [2000000000, ['69279037', '90698825', '38618901']],
  [20000000000, ['65353130', '77737706', '47863826']]
];
const algorithms = ['SHA1', 'SHA256', 'SHA512'];
const rfcSecret = '1234567890123456789012345678901234567890123456789012345678901234';

test('TOTP matches all 18 RFC 6238 vectors, including a leading zero and dates after 2038', async () => {
  for (const [time, expected] of vectors) {
    for (const [index, length] of [20, 32, 64].entries()) {
      const config = {
        secret: otp.encodeBase32(Buffer.from(rfcSecret.slice(0, length))),
        algorithm: algorithms[index], digits: 8, period: 30
      };
      assert.equal(await otp.generateTotp(config, time * 1000, sign), expected[index]);
    }
  }
});

test('Google enrollment QR applies defaults and preserves literal and encoded plus signs', () => {
  const result = otp.parseOtpUri('otpauth://totp/Google%3Afirst+tag%40example.com?secret=jbswy3dpehpk3pxp&issuer=Google');
  assert.deepEqual(result, {
    issuer: 'Google', name: 'first+tag@example.com', secret: 'JBSWY3DPEHPK3PXP',
    algorithm: 'SHA1', digits: 6, period: 30
  });
  assert.equal(otp.parseOtpUri('otpauth://totp/A%2BB?secret=JBSWY3DP&issuer=A%2BB').issuer, 'A+B');
  assert.equal(otp.parseOtpUri('otpauth://totp/Example:Alice%3AWork?secret=JBSWY3DP').name, 'Alice:Work');
});

test('Microsoft-style setup key generates the default six-digit OTP offline', async () => {
  const result = otp.manualAccount(' Microsoft ', ' Alex ', 'gezd gnbv gy3t qojq gezd gnbv gy3t qojq');
  assert.equal(result.issuer, 'Microsoft');
  assert.equal(result.name, 'Alex');
  assert.equal(await otp.generateTotp(result, 59000, sign), '287082');
});

test('period and digit parameters are honored and change exactly at the time boundary', async () => {
  const result = otp.parseOtpUri('otpauth://totp/Alice?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256&digits=8&period=45');
  assert.equal(result.period, 45);
  assert.equal(result.digits, 8);
  assert.equal(result.algorithm, 'SHA256');
  assert.equal(otp.totpStep(44999, result.period), 0);
  assert.equal(otp.totpStep(45000, result.period), 1);
  assert.equal(otp.secondsRemaining(44999, result.period), 1);
  assert.equal(otp.secondsRemaining(45000, result.period), 45);
  assert.notEqual(await otp.generateTotp(result, 44999, sign), await otp.generateTotp(result, 45000, sign));
});

test('invalid enrollment data is rejected before any credential can be saved', () => {
  for (const value of [
    'https://example.com/?secret=JBSWY3DP', 'phonefactor://activate_account',
    'otpauth://hotp/Account?secret=JBSWY3DP&counter=0',
    'otpauth://totp/X?secret=JBSWY3DP&secret=MY',
    'otpauth://totp/X?secret=MZ', 'otpauth://totp/X?secret=A',
    'otpauth://totp/X?secret=JBSWY3DP&algorithm=MD5',
    'otpauth://totp/X?secret=JBSWY3DP&digits=7',
    'otpauth://totp/X?secret=JBSWY3DP&period=0',
    'otpauth://totp/X?secret=JBSWY3DP&period=3e1',
    'otpauth://totp/Google:Alice?secret=JBSWY3DP&issuer=Other',
    'otpauth://totp/%FF?secret=JBSWY3DP'
  ]) assert.throws(() => otp.parseOtpUri(value), { name: 'OtpInputError' });
});

test('Base32 handles padding and binary keys without changing their meaning', () => {
  const bytes = Uint8Array.from([0, 255, 128, 1]);
  assert.equal(otp.encodeBase32(bytes), 'AD7YAAI');
  assert.deepEqual(otp.decodeBase32('ad7yaai='), bytes);
  assert.throws(() => otp.decodeBase32('MY='), { name: 'OtpInputError' });
  assert.throws(() => otp.decodeBase32('ſA'), { name: 'OtpInputError' });
});

// Synthetic records encoded with protobuf field numbers independently of the production decoder.
const field = (tag, bytes) => [tag * 8 + 2, bytes.length, ...bytes];
const text = (tag, value) => field(tag, [...Buffer.from(value)]);
const entry = (name, type) => field(1, [
  ...field(1, [...Buffer.from('Hello!')]), ...text(2, name), ...text(3, 'Google'), 32, 1, 40, 1, 48, type
]);
const migrationUri = payload => 'otpauth-migration://offline?data=' +
  encodeURIComponent(Buffer.from(payload).toString('base64'));

test('Google migration decodes a TOTP account, reports batch position and skips HOTP', () => {
  const uri = migrationUri([
    ...entry('Google:张三@example.com', 2), ...entry('counter-only', 1), 16, 1, 24, 3, 32, 1
  ]);
  const result = migration.parseGoogleMigration(uri, bytes => new TextDecoder('utf-8', { fatal: true }).decode(bytes));
  assert.deepEqual(result, {
    accounts: [{ issuer: 'Google', name: '张三@example.com', secret: 'JBSWY3DPEE',
      algorithm: 'SHA1', digits: 6, period: 30 }],
    skipped: 1, page: 2, pages: 3
  });
});

test('Google migration rejects malformed payloads and invalid batch indices', () => {
  const utf8 = bytes => new TextDecoder().decode(bytes);
  for (const uri of [
    'otpauth-migration://offline?data=invalid!',
    migrationUri([10, 10, 42]),
    migrationUri([...entry('Alice', 2), 16, 2]),
    migrationUri([...entry('Alice', 2), 16, 1, 24, 2, 32, 2])
  ]) assert.throws(() => migration.parseGoogleMigration(uri, utf8), { name: 'OtpInputError' });
});

test('backup restores Unicode labels and the original TOTP parameters', () => {
  const accounts = [
    otp.parseOtpUri('otpauth://totp/Alice?secret=JBSWY3DPEE&algorithm=SHA512&digits=8&period=45'),
    otp.manualAccount('示例服务', '张三+工作@example.com', 'JBSWY3DPEE')
  ];
  assert.deepEqual(parseBackupAccounts(JSON.stringify(accounts)), accounts);
});

test('backup rejects a malformed file or invalid account before any account can be imported', () => {
  const valid = otp.manualAccount('Example', 'Alice', 'JBSWY3DPEE');
  for (const input of [
    '[', '{}', 'null', '[]', JSON.stringify([null]), JSON.stringify([valid, { ...valid, period: 0 }]),
    JSON.stringify([valid, { ...valid, secret: null }])
  ]) assert.throws(() => parseBackupAccounts(input), { name: 'OtpInputError' });
});

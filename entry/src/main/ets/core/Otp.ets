const BASE32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const MAX_KEY_BYTES = 128;

export enum TotpAlgorithm {
  SHA1 = 'SHA1',
  SHA256 = 'SHA256',
  SHA512 = 'SHA512'
}

export interface TotpAccount {
  issuer: string;
  name: string;
  secret: string;
  algorithm: TotpAlgorithm;
  digits: number;
  period: number;
}

export type SignMac = (algorithm: TotpAlgorithm, secret: Uint8Array, message: Uint8Array) => Promise<Uint8Array>;

export class OtpInputError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'OtpInputError';
  }
}

export function decodeBase32(value: string): Uint8Array {
  const compact = value.replace(/\s/g, '');
  const encoded = compact.replace(/=+$/, '');
  const bytes = Math.floor(encoded.length * 5 / 8);
  const padding = compact.length - encoded.length;
  if (!/^[A-Za-z2-7]+$/.test(encoded) || bytes < 1 || bytes > MAX_KEY_BYTES ||
    Math.ceil(bytes * 8 / 5) !== encoded.length ||
    (padding !== 0 && padding !== (8 - encoded.length % 8) % 8)) {
    throw new OtpInputError('请输入有效的 Base32 设置密钥。');
  }

  const result = new Uint8Array(bytes);
  let bits = 0;
  let buffer = 0;
  let position = 0;
  for (let index = 0; index < encoded.length; index++) {
    buffer = (buffer << 5) | BASE32.indexOf(encoded.charAt(index).toUpperCase());
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      result[position++] = buffer >>> bits;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) {
    throw new OtpInputError('设置密钥包含无效的 Base32 尾部。');
  }
  return result;
}

export function encodeBase32(bytes: Uint8Array): string {
  let output = '';
  let bits = 0;
  let buffer = 0;
  for (let index = 0; index < bytes.length; index++) {
    buffer = (buffer << 8) | bytes[index];
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      output += BASE32.charAt((buffer >>> bits) & 31);
    }
    buffer &= (1 << bits) - 1;
  }
  return bits === 0 ? output : output + BASE32.charAt(buffer << (5 - bits));
}

export function checkedAccount(account: TotpAccount): TotpAccount {
  const issuer = account.issuer.trim();
  const name = account.name.trim();
  if (name.length < 1 || name.length > 80 || issuer.length > 60 ||
    /[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]/.test(issuer + name)) {
    throw new OtpInputError('请输入 1 至 80 字符的账户名称，服务商最多 60 字符。');
  }
  if (account.algorithm !== TotpAlgorithm.SHA1 && account.algorithm !== TotpAlgorithm.SHA256 &&
    account.algorithm !== TotpAlgorithm.SHA512) {
    throw new OtpInputError('此验证码的算法不受支持。');
  }
  if (account.digits !== 6 && account.digits !== 8) {
    throw new OtpInputError('验证码长度必须为 6 位或 8 位。');
  }
  if (!Number.isInteger(account.period) || account.period < 1 || account.period > 3600) {
    throw new OtpInputError('验证码刷新周期必须是 1 至 3600 秒。');
  }
  return {
    issuer,
    name,
    secret: encodeBase32(decodeBase32(account.secret)),
    algorithm: account.algorithm,
    digits: account.digits,
    period: account.period
  };
}

export function manualAccount(issuer: string, name: string, secret: string): TotpAccount {
  return checkedAccount({ issuer, name, secret, algorithm: TotpAlgorithm.SHA1, digits: 6, period: 30 });
}

function decodeUriPart(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (_) {
    throw new OtpInputError('设置链接包含无效编码。');
  }
}

export function readQuery(query: string, field: string): string | undefined {
  let value: string | undefined;
  for (const parameter of query.split('&')) {
    const separator = parameter.indexOf('=');
    if (separator < 0 || decodeUriPart(parameter.slice(0, separator)) !== field) {
      continue;
    }
    if (value !== undefined) {
      throw new OtpInputError('设置链接包含重复参数。');
    }
    value = decodeUriPart(parameter.slice(separator + 1));
  }
  return value;
}

export function parseOtpUri(input: string): TotpAccount {
  const uri = input.trim();
  if (/^phonefactor:/i.test(uri)) {
    throw new OtpInputError('这是微软专用激活码。请在账户安全设置中选择其他验证器应用。');
  }
  if (/^otpauth:\/\/hotp\//i.test(uri)) {
    throw new OtpInputError('这个账户使用计数器验证码（HOTP）。请选择基于时间的验证码。');
  }
  const parts = uri.length <= 4096 ? /^otpauth:\/\/totp\/([^/?#]+)\?([^#]+)$/i.exec(uri) : null;
  if (parts === null) {
    throw new OtpInputError('请使用验证器应用的设置二维码，或输入 Base32 设置密钥。');
  }
  const label = decodeUriPart(parts[1]).trim();
  const query = parts[2];
  const separator = label.indexOf(':');
  const labelIssuer = separator < 0 ? '' : label.slice(0, separator).trim();
  const explicitIssuer = readQuery(query, 'issuer')?.trim() ?? '';
  if (labelIssuer && explicitIssuer && labelIssuer !== explicitIssuer) {
    throw new OtpInputError('二维码中的服务商名称不一致。');
  }

  const secret = readQuery(query, 'secret');
  if (!secret) {
    throw new OtpInputError('二维码中缺少设置密钥。');
  }

  const digits = readQuery(query, 'digits') ?? '6';
  const period = readQuery(query, 'period') ?? '30';
  if (!/^\d+$/.test(digits) || !/^\d+$/.test(period)) {
    throw new OtpInputError('二维码中的验证码长度或刷新周期无效。');
  }
  return checkedAccount({
    issuer: explicitIssuer || labelIssuer,
    name: separator < 0 ? label : label.slice(separator + 1),
    secret,
    algorithm: (readQuery(query, 'algorithm') ?? 'SHA1').toUpperCase() as TotpAlgorithm,
    digits: Number(digits),
    period: Number(period)
  });
}

export function totpStep(timeMs: number, period: number): number {
  return Math.floor(timeMs / 1000 / period);
}

export function secondsRemaining(timeMs: number, period: number): number {
  return period - Math.floor(timeMs / 1000) % period;
}

export async function generateTotp(account: TotpAccount, timeMs: number, sign: SignMac): Promise<string> {
  let counter = totpStep(timeMs, account.period);
  if (!Number.isSafeInteger(counter) || counter < 0) {
    throw new Error('设备时间无效。');
  }
  const message = new Uint8Array(8);
  for (let index = 7; index >= 0; index--) {
    message[index] = counter % 256;
    counter = Math.floor(counter / 256);
  }

  const secret = decodeBase32(account.secret);
  try {
    const digest = await sign(account.algorithm, secret, message);
    if (digest.length < 20) {
      throw new Error('验证码计算失败。');
    }
    const offset = digest[digest.length - 1] & 15;
    const value = ((digest[offset] & 127) << 24) |
      (digest[offset + 1] << 16) | (digest[offset + 2] << 8) | digest[offset + 3];
    return (value % Math.pow(10, account.digits)).toString().padStart(account.digits, '0');
  } finally {
    secret.fill(0);
  }
}

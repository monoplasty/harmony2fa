import { checkedAccount, encodeBase32, OtpInputError, readQuery, TotpAlgorithm } from './Otp';
import type { TotpAccount } from './Otp';


const BASE64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export interface GoogleMigrationPage {
  accounts: TotpAccount[];
  skipped: number;
  page: number;
  pages: number;
}

type DecodeUtf8 = (bytes: Uint8Array) => string;

function invalidExport(): OtpInputError {
  return new OtpInputError('Google Authenticator 迁移码已损坏或格式不受支持。');
}

function decodePayload(data: string): Uint8Array {
  const base64 = data.replace(/-/g, '+').replace(/_/g, '/');
  const encoded = base64.replace(/=+$/, '');
  const padding = base64.length - encoded.length;
  if (!/^[A-Za-z0-9+/]+$/.test(encoded) || encoded.length % 4 === 1 ||
    (padding !== 0 && padding !== (4 - encoded.length % 4) % 4)) {
    throw invalidExport();
  }

  const output = new Uint8Array(Math.floor(encoded.length * 6 / 8));
  let bits = 0;
  let buffer = 0;
  let position = 0;
  for (let index = 0; index < encoded.length; index++) {
    buffer = (buffer << 6) | BASE64.indexOf(encoded[index]);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      output[position++] = buffer >>> bits;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) {
    throw invalidExport();
  }
  return output;
}

class ProtoReader {
  private data: Uint8Array;
  private offset: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  hasNext(): boolean {
    return this.offset < this.data.length;
  }

  private nextByte(): number {
    if (!this.hasNext()) {
      throw invalidExport();
    }
    return this.data[this.offset++];
  }

  uint32(): number {
    let value = 0;
    for (let index = 0; index < 5; index++) {
      const byte = this.nextByte();
      value += (byte & 127) * Math.pow(128, index);
      if (byte < 128 && value <= 0xffffffff) {
        return value;
      }
    }
    throw invalidExport();
  }

  tag(): number {
    const tag = this.uint32();
    if (tag < 8) {
      throw invalidExport();
    }
    return tag;
  }

  bytes(): Uint8Array {
    const length = this.uint32();
    const start = this.offset;
    this.advance(length);
    return this.data.subarray(start, this.offset);
  }

  private advance(length: number): void {
    if (length > this.data.length - this.offset) {
      throw invalidExport();
    }
    this.offset += length;
  }

  skip(wire: number): void {
    switch (wire) {
      case 0:
        for (let index = 0; index < 10; index++) {
          if (this.nextByte() < 128) {
            return;
          }
        }
        break;
      case 1:
        this.advance(8);
        return;
      case 2:
        this.advance(this.uint32());
        return;
      case 5:
        this.advance(4);
        return;
    }
    throw invalidExport();
  }
}

function readAccount(bytes: Uint8Array, decodeUtf8: DecodeUtf8): TotpAccount | undefined {
  const reader = new ProtoReader(bytes);
  let secret = new Uint8Array(0);
  let name = '';
  let issuer = '';
  let algorithm = 0;
  let digits = 0;
  let type = 0;
  while (reader.hasNext()) {
    const tag = reader.tag();
    switch (tag) {
      case 10:
        secret = reader.bytes();
        break;
      case 18:
        name = decodeUtf8(reader.bytes());
        break;
      case 26:
        issuer = decodeUtf8(reader.bytes()).trim();
        break;
      case 32:
        algorithm = reader.uint32();
        break;
      case 40:
        digits = reader.uint32();
        break;
      case 48:
        type = reader.uint32();
        break;
      default:
        reader.skip(tag & 7);
    }
  }

  if (type !== 2 || algorithm > 3 || digits > 2) {
    return undefined;
  }
  const separator = name.indexOf(':');
  if (separator > 0) {
    const prefix = name.slice(0, separator).trim();
    if (!issuer || prefix === issuer) {
      issuer = prefix;
      name = name.slice(separator + 1);
    }
  }
  return checkedAccount({
    issuer, name, secret: encodeBase32(secret), period: 30, digits: digits === 2 ? 8 : 6,
    algorithm: algorithm === 3 ? TotpAlgorithm.SHA512 : algorithm === 2 ? TotpAlgorithm.SHA256 : TotpAlgorithm.SHA1
  });
}

export function parseGoogleMigration(input: string, decodeUtf8: DecodeUtf8): GoogleMigrationPage {
  const uri = input.trim();
  const parts = uri.length <= 16384 ? /^otpauth-migration:\/\/offline\?([^#]+)$/i.exec(uri) : null;
  const data = parts === null ? undefined : readQuery(parts[1], 'data');
  if (!data) {
    throw invalidExport();
  }

  const payload = decodePayload(data);
  try {
    const reader = new ProtoReader(payload);
    const accounts: TotpAccount[] = [];
    let skipped = 0;
    let version = 0;
    let pages = 1;
    let index = 0;
    while (reader.hasNext()) {
      const tag = reader.tag();
      switch (tag) {
        case 10: {
          const bytes = reader.bytes();
          try {
            const account = readAccount(bytes, decodeUtf8);
            if (account === undefined) {
              skipped++;
            } else {
              accounts.push(account);
            }
          } catch (_) {
            skipped++;
          }
          break;
        }
        case 16:
          version = reader.uint32();
          break;
        case 24:
          pages = reader.uint32();
          break;
        case 32:
          index = reader.uint32();
          break;
        default:
          reader.skip(tag & 7);
      }
    }
    if (version !== 1 || pages < 1 || index >= pages || accounts.length + skipped === 0) {
      throw invalidExport();
    }
    return { accounts, skipped, page: index + 1, pages };
  } finally {
    payload.fill(0);
  }
}

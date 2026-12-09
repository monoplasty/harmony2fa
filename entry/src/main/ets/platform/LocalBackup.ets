import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { parseBackupAccounts } from '../core/Backup';
import { OtpInputError, TotpAccount } from '../core/Otp';
import { decodeUtf8 } from './DeviceOtp';

const encoder = util.TextEncoder.create('utf-8');
const MAGIC = encoder.encodeInto('HARMONY2FA\x01');
const SALT_BYTES = 16;
const IV_BYTES = 12;
const TAG_BYTES = 16;
const HEADER_BYTES = MAGIC.length + SALT_BYTES + IV_BYTES;
const MAX_BACKUP_BYTES = 4 * 1024 * 1024;
const PBKDF2_ITERATIONS = 600000;

async function backupKey(password: string, salt: Uint8Array): Promise<cryptoFramework.SymKey> {
  const passwordBytes = encoder.encodeInto(password);
  try {
    const result = await cryptoFramework.createKdf('PBKDF2|SHA256').generateSecret({
      algName: 'PBKDF2', password: passwordBytes, salt, iterations: PBKDF2_ITERATIONS, keySize: 32
    } as cryptoFramework.PBKDF2Spec);
    try {
      return await cryptoFramework.createSymKeyGenerator('AES256').convertKey(result);
    } finally {
      result.data.fill(0);
    }
  } finally {
    passwordBytes.fill(0);
  }
}

function gcmParams(header: Uint8Array, tag: Uint8Array): cryptoFramework.GcmParamsSpec {
  return {
    algName: 'GcmParamsSpec',
    iv: { data: header.subarray(MAGIC.length + SALT_BYTES) },
    aad: { data: header },
    authTag: { data: tag }
  };
}

async function encryptBackup(accounts: TotpAccount[], password: string): Promise<Uint8Array> {
  const plaintext = encoder.encodeInto(JSON.stringify(accounts));
  try {
    if (plaintext.length + HEADER_BYTES + TAG_BYTES > MAX_BACKUP_BYTES) {
      throw new OtpInputError('账户数据超过 4 MB，无法导出为单个备份。');
    }
    const random = await cryptoFramework.createRandom().generateRandom(SALT_BYTES + IV_BYTES);
    const header = new Uint8Array(HEADER_BYTES);
    header.set(MAGIC);
    header.set(random.data, MAGIC.length);
    const key = await backupKey(password, header.subarray(MAGIC.length, MAGIC.length + SALT_BYTES));
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, gcmParams(header, new Uint8Array(TAG_BYTES)));
    const encrypted = await cipher.doFinal({ data: plaintext });
    const bytes = new Uint8Array(header.length + encrypted.data.length);
    bytes.set(header);
    // CryptoFramework appends the authentication tag to the ciphertext.
    bytes.set(encrypted.data, header.length);
    return bytes;
  } finally {
    plaintext.fill(0);
  }
}

function checkHeader(bytes: Uint8Array): void {
  if (bytes.length <= HEADER_BYTES + TAG_BYTES || !MAGIC.every((byte: number, index: number) => bytes[index] === byte)) {
    throw new OtpInputError('文件不是受支持的动态验证令牌备份，或备份已损坏。');
  }
}

export async function unlockBackup(bytes: Uint8Array, password: string): Promise<TotpAccount[]> {
  const header = bytes.subarray(0, HEADER_BYTES);
  const tagStart = bytes.length - TAG_BYTES;
  let plaintext: cryptoFramework.DataBlob;
  try {
    const key = await backupKey(password, header.subarray(MAGIC.length, MAGIC.length + SALT_BYTES));
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, gcmParams(header, bytes.subarray(tagStart)));
    plaintext = await cipher.doFinal({ data: bytes.subarray(HEADER_BYTES, tagStart) });
  } catch (_) {
    throw new OtpInputError('无法解密备份。请检查密码，或确认文件是否完整。');
  }
  try {
    return parseBackupAccounts(decodeUtf8(plaintext.data));
  } finally {
    plaintext.data.fill(0);
  }
}

export async function selectBackup(context: common.Context): Promise<Uint8Array | undefined> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const uris = await new picker.DocumentViewPicker(context).select(options);
  if (uris.length === 0) {
    return undefined;
  }

  const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_ONLY);
  try {
    const info = await fileIo.stat(file.fd);
    if (!info.isFile() || info.size > MAX_BACKUP_BYTES || info.size <= HEADER_BYTES + TAG_BYTES) {
      throw new OtpInputError('请选择一个完整的备份文件，文件大小须小于或等于 4 MB。');
    }
    const bytes = new Uint8Array(info.size);
    const chunk = new ArrayBuffer(Math.min(info.size, 65536));
    for (let position = 0; position < bytes.length;) {
      const length = Math.min(chunk.byteLength, bytes.length - position);
      const read = await fileIo.read(file.fd, chunk, { length });
      if (read === 0) {
        throw new OtpInputError('备份文件读取不完整。');
      }
      bytes.set(new Uint8Array(chunk, 0, read), position);
      position += read;
    }
    if (await fileIo.read(file.fd, chunk, { length: 1 }) !== 0) {
      throw new OtpInputError('备份文件在读取时发生变化，请重新选择。');
    }
    checkHeader(bytes);
    return bytes;
  } finally {
    await fileIo.close(file);
  }
}

export async function exportBackup(context: common.Context, accounts: TotpAccount[], password: string): Promise<boolean> {
  const bytes = await encryptBackup(accounts, password);
  const options = new picker.DocumentSaveOptions();
  const date = new Date().toISOString().replace(/[:.]/g, '-');
  options.newFileNames = [`harmony2fa-${date}.h2fa`];
  const uris = await new picker.DocumentViewPicker(context).save(options);
  if (uris.length === 0) {
    return false;
  }

  const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    const buffer = bytes.buffer as ArrayBuffer;
    for (let position = 0; position < buffer.byteLength;) {
      const written = await fileIo.write(file.fd, position === 0 ? buffer : buffer.slice(position));
      if (written === 0) {
        throw new Error('备份文件写入不完整。');
      }
      position += written;
    }
    await fileIo.fsync(file.fd);
  } finally {
    await fileIo.close(file);
  }
  return true;
}

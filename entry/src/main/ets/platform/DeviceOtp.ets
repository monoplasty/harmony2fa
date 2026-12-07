import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { TotpAlgorithm } from '../core/Otp';

export function decodeUtf8(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
}

export async function signHmac(algorithm: TotpAlgorithm, key: Uint8Array, message: Uint8Array): Promise<Uint8Array> {
  if (canIUse('SystemCapability.Security.CryptoFramework.Mac') &&
    canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey')) {
    try {
      const signer = cryptoFramework.createMac(algorithm);
      const generator = cryptoFramework.createSymKeyGenerator('HMAC');
      const signingKey = await generator.convertKey({ data: key });
      await signer.init(signingKey);
      await signer.update({ data: message });
      return (await signer.doFinal()).data;
    } catch (_) {
      throw new Error('系统无法计算验证码。');
    }
  }
  throw new Error('设备缺少验证码计算所需的系统能力。');
}

export async function copyCode(code: string): Promise<void> {
  const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
  const property = data.getProperty();
  property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
  data.setProperty(property);
  try {
    await pasteboard.getSystemPasteboard().setData(data);
  } catch (_) {
    throw new Error('系统剪贴板写入失败。');
  }
}

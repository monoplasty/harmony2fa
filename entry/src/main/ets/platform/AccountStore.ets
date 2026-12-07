import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { checkedAccount, TotpAccount } from '../core/Otp';
import { decodeUtf8 } from './DeviceOtp';

const BATCH_SIZE = 32;
const NOT_FOUND = 24000002;

export interface StoredAccount {
  id: string;
  account: TotpAccount;
}

const encoder = util.TextEncoder.create('utf-8');
const storeLabel = encoder.encodeInto('offline-auth.totp.v1');

function assetById(id: string): asset.AssetMap {
  const attributes: asset.AssetMap = new Map();
  attributes.set(asset.Tag.ALIAS, encoder.encodeInto(id));
  return attributes;
}

function readStoredAccount(row: asset.AssetMap): StoredAccount {
  const alias = row.get(asset.Tag.ALIAS);
  const secret = row.get(asset.Tag.SECRET);
  if (!(alias instanceof Uint8Array) || !(secret instanceof Uint8Array)) {
    throw new Error('关键资产缺少账户信息。');
  }
  try {
    const stored = JSON.parse(decodeUtf8(secret)) as TotpAccount;
    return { id: decodeUtf8(alias), account: checkedAccount(stored) };
  } finally {
    secret.fill(0);
  }
}

async function queryAssets(query: asset.AssetMap): Promise<asset.AssetMap[]> {
  try {
    return await asset.query(query);
  } catch (error) {
    if ((error as BusinessError).code === NOT_FOUND) {
      return [];
    }
    throw new Error('关键资产查询失败。');
  }
}

export async function loadAccounts(): Promise<StoredAccount[]> {
  const accounts: StoredAccount[] = [];
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.DATA_LABEL_NORMAL_1, storeLabel);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
  query.set(asset.Tag.RETURN_LIMIT, BATCH_SIZE);
  for (let offset = 0; ; offset += BATCH_SIZE) {
    if (offset > 0) {
      query.set(asset.Tag.RETURN_OFFSET, offset);
    }
    const page = await queryAssets(query);
    // The platform only returns decrypted data for a query by a single alias.
    for (const attributes of page) {
      const alias = attributes.get(asset.Tag.ALIAS);
      if (!(alias instanceof Uint8Array)) {
        throw new Error('关键资产缺少账户标识。');
      }
      const lookup: asset.AssetMap = new Map();
      lookup.set(asset.Tag.ALIAS, alias);
      lookup.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const match = await queryAssets(lookup);
      if (match.length > 0) {
        accounts.push(readStoredAccount(match[0]));
      }
    }
    if (page.length < BATCH_SIZE) {
      return accounts;
    }
  }
}

export async function addAccount(account: TotpAccount): Promise<StoredAccount> {
  const encoded = encoder.encodeInto(JSON.stringify(account));
  try {
    const id = util.generateRandomUUID();
    const attributes = assetById(id);
    attributes.set(asset.Tag.SECRET, encoded);
    attributes.set(asset.Tag.DATA_LABEL_NORMAL_1, storeLabel);
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    await asset.add(attributes);
    return { id, account };
  } catch (_) {
    throw new Error('关键资产保存失败。');
  } finally {
    encoded.fill(0);
  }
}

export async function removeAccount(id: string): Promise<void> {
  try {
    await asset.remove(assetById(id));
  } catch (error) {
    if ((error as BusinessError).code !== NOT_FOUND) {
      throw new Error('关键资产删除失败。');
    }
  }
}

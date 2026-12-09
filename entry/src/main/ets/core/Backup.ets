import { checkedAccount, OtpInputError } from './Otp';
import type { TotpAccount } from './Otp';

export function parseBackupAccounts(json: string): TotpAccount[] {
  try {
    const accounts = JSON.parse(json) as TotpAccount[];
    if (Array.isArray(accounts) && accounts.length > 0) {
      return accounts.map((account: TotpAccount) => checkedAccount(account));
    }
  } catch (_) {
    // Reject the entire backup if any account is invalid.
  }
  throw new OtpInputError('备份中的账户数据无效。');
}

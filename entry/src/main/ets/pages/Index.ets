import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { privacyManager } from '@kit.AppGalleryKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { parseGoogleMigration } from '../core/GoogleMigration';
import {
  generateTotp, manualAccount, OtpInputError, parseOtpUri, secondsRemaining, totpStep, TotpAccount
} from '../core/Otp';
import { addAccount, loadAccounts, removeAccount, StoredAccount } from '../platform/AccountStore';
import { saveTheme, THEME_STORAGE_KEY } from '../platform/AppTheme';
import { copyCode, decodeUtf8, signHmac } from '../platform/DeviceOtp';
import { exportBackup, selectBackup, unlockBackup } from '../platform/LocalBackup';

const PRIVACY_SERVICE_NOT_CONFIGURED = 1006700003;

enum PageMode {
  List,
  Settings,
  Google,
  BackupImport,
  BackupExport,
  Manual,
  Review
}

interface CodeRow {
  id: string;
  issuer: string;
  name: string;
  period: number;
  step: number;
  code: string;
}

@Extend(Button)
function actionStyle(background: Resource, foreground: Resource, height: number) {
  .type(ButtonType.Capsule)
  .height(height)
  .backgroundColor(background)
  .fontColor(foreground)
  .fontSize(14)
  .fontWeight(FontWeight.Medium)
  .padding({ left: 12, right: 12 })
}

@Extend(TextInput)
function formStyle() {
  .width('100%')
  .height(44)
  .backgroundColor($r('app.color.page_background'))
  .fontColor($r('app.color.ink'))
  .placeholderColor($r('app.color.muted'))
  .borderRadius(12)
  .enableAutoFill(false)
}

@Styles
function cardSurface() {
  .width('100%')
  .padding(12)
  .backgroundColor($r('app.color.surface'))
  .border({ width: 1, color: $r('app.color.border') })
  .borderRadius(18)
}

@Entry
@Component
struct Index {
  @StorageProp(THEME_STORAGE_KEY) private colorMode: ConfigurationConstant.ColorMode =
    ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @State private screen: PageMode = PageMode.List;
  @State private rows: CodeRow[] = [];
  @State private now: number = Date.now();
  @State private loaded: boolean = false;
  @State private busy: boolean = false;
  @State private notice: string = '';
  @State private error: string = '';
  @State private search: string = '';
  @State private issuer: string = '';
  @State private name: string = '';
  @State private setupKey: string = '';
  @State private hasBackupFile: boolean = false;
  @State private backupPassword: string = '';
  @State private backupConfirmation: string = '';
  @State private reviewNames: string[] = [];
  @State private reviewSkipped: number = 0;
  @State private reviewBatch: string = '';
  @State private privacyRevoked: boolean = false;

  private accounts: StoredAccount[] = [];
  private pending: TotpAccount[] = [];
  private backupBytes: Uint8Array | undefined;
  private reviewFrom: PageMode = PageMode.List;
  private codeCache = new Map<string, CodeRow>();
  private timer: number = -1;
  private visible: boolean = false;
  private refreshing: boolean = false;
  private revision: number = 0;

  onPageShow(): void {
    this.visible = true;
    // HarmonyOS handles first-launch consent for the distributed app.
    this.startAccountUpdates();
  }

  private async openPrivacyPolicy(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    if (!context || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      if (canIUse('SystemCapability.AppGalleryService.PrivacyManager')) {
        const link = privacyManager.getAppPrivacyMgmtInfo().privacyInfo.find(
          (entry: privacyManager.AppPrivacyLink) =>
            entry.type === privacyManager.AppPrivacyLinkType.PRIVACY_STATEMENT_LINK);
        if (link?.url.startsWith('https://')) {
          await context.openLink(link.url, { appLinkingOnly: false });
          return;
        }
      }
      this.error = '此版本暂时无法查看华为托管的隐私声明。';
    } catch (error) {
      this.error = (error as BusinessError).code === PRIVACY_SERVICE_NOT_CONFIGURED ?
        '当前安装版本未启用华为隐私托管。' : '暂时无法打开华为托管的隐私声明，请稍后重试。';
    } finally {
      this.busy = false;
    }
  }

  private confirmPrivacyRevocation(): void {
    this.getUIContext().showAlertDialog({
      title: '撤回隐私同意',
      message: '撤回后应用将退出，本机账户会保留。再次打开时，系统会重新提示阅读隐私声明。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '撤回同意', action: () => this.revokePrivacyConsent() }
    });
  }

  private async revokePrivacyConsent(): Promise<void> {
    if (this.busy || this.privacyRevoked) {
      return;
    }
    this.error = '';
    try {
      if (!canIUse('SystemCapability.AppGalleryService.PrivacyManager')) {
        this.error = '当前设备无法使用华为隐私管理服务。';
        return;
      }
      privacyManager.disableService();
    } catch (error) {
      this.error = (error as BusinessError).code === PRIVACY_SERVICE_NOT_CONFIGURED ?
        '当前安装版本未启用华为隐私托管。' : '暂时无法撤回隐私同意，请稍后重试。';
      return;
    }

    this.privacyRevoked = true;
    this.stopAccountUpdates();
    this.accounts = [];
    await this.exitAfterPrivacyRevocation();
  }

  private async exitAfterPrivacyRevocation(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    try {
      await context?.terminateSelf();
    } catch (_) {
      this.error = '暂时无法退出。你可以使用系统返回操作关闭应用。';
    }
  }

  private startAccountUpdates(): void {
    if (this.privacyRevoked || !this.visible) {
      return;
    }
    this.tick();
    if (this.timer < 0) {
      this.timer = setInterval(() => this.tick(), 250);
    }
    if (!this.loaded) {
      this.readAccounts();
    }
  }

  onPageHide(): void {
    this.visible = false;
    this.stopAccountUpdates();
  }

  private stopAccountUpdates(): void {
    this.revision++;
    this.rows = [];
    this.codeCache.clear();
    this.setupKey = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  aboutToDisappear(): void {
    this.onPageHide();
  }

  onBackPress(): boolean {
    if (this.privacyRevoked || this.screen === PageMode.List) {
      return false;
    }
    if (!this.busy) {
      this.goBack();
    }
    return true;
  }

  private tick(): void {
    const time = Date.now();
    if (Math.floor(time / 1000) !== Math.floor(this.now / 1000)) {
      this.now = time;
    }
    if (this.loaded && this.visible && this.screen === PageMode.List && !this.refreshing &&
      this.accounts.some((record: StoredAccount) =>
        this.codeCache.get(record.id)?.step !== totpStep(time, record.account.period))) {
      this.refreshCodes(time);
    }
  }

  private async readAccounts(): Promise<void> {
    if (this.privacyRevoked || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      this.accounts = await loadAccounts();
      this.loaded = true;
      this.tick();
    } catch (_) {
      this.error = '暂时无法读取安全存储。请解锁设备后重试。';
    } finally {
      this.busy = false;
    }
  }

  private async codeRow(record: StoredAccount, time: number): Promise<CodeRow> {
    const account = record.account;
    const step = totpStep(time, account.period);
    const cached = this.codeCache.get(record.id);
    if (cached?.step === step) {
      return cached;
    }

    let code = '';
    try {
      code = await generateTotp(account, time, signHmac);
    } catch (_) {
      // An unavailable code must never be presented as a valid numeric OTP.
    }
    return { id: record.id, issuer: account.issuer, name: account.name, period: account.period, step, code };
  }

  private async refreshCodes(time: number): Promise<void> {
    this.refreshing = true;
    const revision = this.revision;
    try {
      const rows = await Promise.all(this.accounts.map((record: StoredAccount) => this.codeRow(record, time)));
      if (this.visible && revision === this.revision) {
        this.codeCache.clear();
        for (const row of rows) {
          this.codeCache.set(row.id, row);
        }
        this.rows = rows;
      }
    } finally {
      this.refreshing = false;
    }
  }

  private filteredRows(): CodeRow[] {
    const term = this.search.trim().toLowerCase();
    return this.rows.filter((row: CodeRow) => (row.issuer + ' ' + row.name).toLowerCase().includes(term));
  }

  private displayCode(row: CodeRow): string {
    if (row.step !== totpStep(this.now, row.period)) {
      return '··· ···';
    }
    if (!row.code) {
      return '暂不可用';
    }
    const half = row.code.length / 2;
    return row.code.slice(0, half) + ' ' + row.code.slice(half);
  }

  private navigate(screen: PageMode): void {
    this.issuer = '';
    this.name = '';
    this.setupKey = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    this.backupBytes = undefined;
    this.hasBackupFile = false;
    this.pending = [];
    this.reviewNames = [];
    this.reviewSkipped = 0;
    this.reviewBatch = '';
    this.error = '';
    this.notice = '';
    this.screen = screen;
    this.tick();
  }

  private goBack(): void {
    if (this.screen === PageMode.Review) {
      this.navigate(this.reviewFrom);
    } else if (this.screen === PageMode.Google ||
      this.screen === PageMode.BackupImport || this.screen === PageMode.BackupExport) {
      this.navigate(PageMode.Settings);
    } else {
      this.navigate(PageMode.List);
    }
  }

  private showReview(accounts: TotpAccount[], from: PageMode, skipped: number = 0, batch: string = ''): void {
    this.pending = accounts;
    this.reviewFrom = from;
    this.reviewSkipped = skipped;
    this.reviewBatch = batch;
    this.reviewNames = accounts.map((account: TotpAccount): string =>
      account.issuer ? `${account.issuer} · ${account.name}` : account.name);
    this.error = '';
    this.setupKey = '';
    this.screen = PageMode.Review;
  }

  private reviewUri(input: string, googleOnly: boolean = false): void {
    const from = googleOnly ? PageMode.Google : PageMode.List;
    if (/^otpauth-migration:/i.test(input)) {
      const result = parseGoogleMigration(input, decodeUtf8);
      const batch = result.pages > 1 ? `此二维码为第 ${result.page}/${result.pages} 张。请逐张扫描迁移码。` : '';
      this.showReview(result.accounts, from, result.skipped, batch);
    } else if (googleOnly) {
      throw new OtpInputError('请扫描 Google Authenticator「导出账号」生成的二维码。');
    } else {
      this.showReview([parseOtpUri(input)], from);
    }
  }

  private async scan(googleOnly: boolean = false): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.busy) {
      return;
    }
    this.busy = true;
    this.notice = '';
    this.error = '';
    try {
      const result = await scanBarcode.startScanForResult(context, {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableAlbum: true,
        enableMultiMode: false
      });
      this.reviewUri(result.originalValue.trim(), googleOnly);
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
      } else if ((error as BusinessError).code !== 1000500002) {
        this.error = googleOnly ? '无法完成扫码，请重试或从相册选择迁移二维码。' :
          '无法完成扫码。你也可以手动输入设置密钥。';
      }
    } finally {
      this.busy = false;
    }
  }

  private async saveManual(): Promise<void> {
    const input = this.setupKey.trim();
    try {
      if (/^(otpauth|otpauth-migration|phonefactor):/i.test(input)) {
        this.reviewUri(input);
      } else {
        await this.saveAccounts([manualAccount(this.issuer, this.name, input)]);
      }
    } catch (error) {
      this.error = error instanceof OtpInputError ? error.message : '无法读取设置密钥。';
    }
  }

  private async toggleTheme(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.busy) {
      return;
    }
    const mode = this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.busy = true;
    this.error = '';
    try {
      await saveTheme(context, mode);
    } catch (_) {
      this.error = '暂时无法切换主题，请重试。';
    } finally {
      this.busy = false;
    }
  }

  private async chooseBackup(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.busy || !this.loaded) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.backupPassword = '';
    this.backupBytes = undefined;
    this.hasBackupFile = false;
    try {
      this.backupBytes = await selectBackup(context);
      this.hasBackupFile = this.backupBytes !== undefined;
    } catch (error) {
      this.error = error instanceof OtpInputError ? error.message : '无法读取备份文件，请重新选择。';
    } finally {
      this.busy = false;
    }
  }

  private async openBackup(): Promise<void> {
    const bytes = this.backupBytes;
    if (!bytes || !this.backupPassword || this.busy || !this.loaded) {
      return;
    }
    const password = this.backupPassword;
    this.busy = true;
    this.error = '';
    this.backupPassword = '';
    try {
      const accounts = await unlockBackup(bytes, password);
      this.backupBytes = undefined;
      this.hasBackupFile = false;
      this.showReview(accounts, PageMode.Settings);
    } catch (error) {
      this.error = error instanceof OtpInputError ? error.message : '无法读取备份中的账户。';
    } finally {
      this.busy = false;
    }
  }

  private async writeBackup(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.busy || !this.loaded || this.accounts.length === 0) {
      return;
    }
    if (this.backupPassword !== this.backupConfirmation) {
      this.error = '两次输入的密码不一致。';
      return;
    }
    const password = this.backupPassword;
    if (password.trim().length < 12) {
      this.error = '请输入至少 12 个字符的备份密码。';
      return;
    }
    this.busy = true;
    this.error = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    try {
      const accounts = this.accounts.map((record: StoredAccount): TotpAccount => record.account);
      if (await exportBackup(context, accounts, password)) {
        this.navigate(PageMode.Settings);
        this.notice = `已导出 ${accounts.length} 个账户。`;
      }
    } catch (error) {
      this.error = error instanceof OtpInputError ? error.message : '无法保存备份，请检查文件保存位置后重试。';
    } finally {
      this.busy = false;
    }
  }

  private isDuplicate(account: TotpAccount): boolean {
    return this.accounts.some((record: StoredAccount) =>
      record.account.name === account.name && record.account.issuer === account.issuer &&
      record.account.secret === account.secret && record.account.period === account.period &&
      record.account.algorithm === account.algorithm && record.account.digits === account.digits);
  }

  private async saveAccounts(accounts: TotpAccount[]): Promise<void> {
    if (this.busy || !this.loaded || accounts.length === 0) {
      return;
    }
    this.busy = true;
    this.error = '';
    let added = 0;
    let duplicates = 0;
    let failed = false;
    try {
      for (const account of accounts) {
        if (this.isDuplicate(account)) {
          duplicates++;
        } else {
          const saved = await addAccount(account);
          this.accounts.push(saved);
          added++;
        }
      }
    } catch (_) {
      failed = true;
    } finally {
      this.busy = false;
    }

    this.revision++;
    if (failed) {
      this.error = `已保存 ${added} 个账户。安全存储写入中断，请解锁设备后重试。`;
      return;
    }
    this.search = '';
    const skipped = this.reviewSkipped;
    const destination = this.screen === PageMode.Review ? this.reviewFrom : PageMode.List;
    this.navigate(destination);
    this.notice = `已添加 ${added} 个账户`;
    if (duplicates > 0) {
      this.notice += `，已跳过 ${duplicates} 个重复账户`;
    }
    if (skipped > 0) {
      this.notice += `，另有 ${skipped} 个账户无法导入`;
    }
    this.notice += '。';
  }

  private async copy(id: string): Promise<void> {
    if (this.busy) {
      return;
    }
    const record = this.accounts.find((candidate: StoredAccount) => candidate.id === id);
    if (record === undefined) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.notice = '';
    try {
      const time = Date.now();
      if (secondsRemaining(time, record.account.period) < 2 && record.account.period > 1) {
        this.notice = '验证码即将刷新，请在下一轮复制。';
        return;
      }
      const row = await this.codeRow(record, time);
      if (!row.code || row.step !== totpStep(Date.now(), record.account.period)) {
        this.error = '当前验证码无法复制，请稍后重试。';
        return;
      }
      await copyCode(row.code);
      this.getUIContext().getPromptAction().showToast({ message: '已复制验证码', duration: 1500 });
    } catch (_) {
      this.error = '复制失败，请手动输入验证码。';
    } finally {
      this.busy = false;
    }
  }

  private confirmRemoval(row: CodeRow): void {
    this.getUIContext().showAlertDialog({
      title: '删除账户',
      message: `确认删除「${row.name}」的本地密钥？请先确认你持有该服务的恢复码或其他验证方式。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => this.deleteAccount(row.id) }
    });
  }

  private async deleteAccount(id: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    this.notice = '';
    try {
      await removeAccount(id);
      this.revision++;
      this.accounts = this.accounts.filter((record: StoredAccount) => record.id !== id);
      this.rows = this.rows.filter((row: CodeRow) => row.id !== id);
      this.codeCache.delete(id);
      this.notice = '账户已删除。';
    } catch (_) {
      this.error = '暂时无法删除账户，请重试。';
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private pageHeader(title: string) {
    Row({ space: 8 }) {
      Button() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(20)
          .fontColor([$r('app.color.accent_text')])
      }
      .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
      .width(44)
      .padding(0)
      .accessibilityText('返回')
      .enabled(!this.busy)
      .onClick(() => this.goBack())
      Text(title)
        .fontSize(26)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
    }
    .width('100%')
  }

  @Builder
  private feedback() {
    if (this.error.length > 0) {
      Text(this.error)
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.danger'))
        .width('100%')
    }
    if (this.notice.length > 0) {
      Text(this.notice)
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.accent_text'))
        .width('100%')
    }
  }

  @Builder
  private accountCard(row: CodeRow) {
    Column({ space: 6 }) {
      Column({ space: 2 }) {
        Text(row.issuer || row.name)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (row.issuer.length > 0) {
          Text(row.name)
            .fontSize(14)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')

      Row({ space: 8 }) {
        Text(this.displayCode(row))
          .fontFamily('monospace')
          .fontSize(34)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_text'))
          .letterSpacing(1)
          .layoutWeight(1)
        Button('复制')
          .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
          .enabled(!this.busy && !!row.code && row.step === totpStep(this.now, row.period))
          .onClick(() => this.copy(row.id))
      }
      .width('100%')

      Progress({ value: secondsRemaining(this.now, row.period), total: row.period, type: ProgressType.Linear })
        .width('100%')
        .color($r('app.color.accent'))
        .backgroundColor($r('app.color.accent_soft'))
        .style({ strokeWidth: 3 })

      Row({ space: 8 }) {
        Text(`${secondsRemaining(this.now, row.period)} 秒后刷新`)
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        Button('删除')
          .actionStyle($r('app.color.surface'), $r('app.color.muted'), 44)
          .enabled(!this.busy)
          .onClick(() => this.confirmRemoval(row))
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .cardSurface()
  }

  @Builder
  private listScreen() {
    Row({ space: 8 }) {
      Image($r('app.media.start_icon'))
        .width(44)
        .height(44)
        .backgroundColor($r('app.color.accent'))
        .borderRadius(12)
        .accessibilityLevel('no')
      Column({ space: 2 }) {
        Text($r('app.string.app_name'))
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('离线两步验证')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Row({ space: 8 }) {
        Button() {
          SymbolGlyph(this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            $r('sys.symbol.sun_max') : $r('sys.symbol.moon'))
            .fontSize(21)
            .fontColor([$r('app.color.accent_text')])
        }
        .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
        .width(44)
        .padding(0)
        .accessibilityText(this.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? '切换到浅色主题' : '切换到深色主题')
        .enabled(!this.busy)
        .onClick(() => this.toggleTheme())
        Button() {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(21)
            .fontColor([$r('app.color.accent_text')])
        }
        .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
        .width(44)
        .padding(0)
        .accessibilityText('设置')
        .enabled(!this.busy)
        .onClick(() => this.navigate(PageMode.Settings))
      }
    }
    .width('100%')

    Search({ placeholder: '搜索服务商或账户', value: this.search })
      .width('100%')
      .height(44)
      .backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.border') })
      .fontColor($r('app.color.ink'))
      .placeholderColor($r('app.color.muted'))
      .textFont({ size: 15 })
      .accessibilityText('搜索服务商或账户')
      .onChange((value: string) => this.search = value)

    Row({ space: 8 }) {
      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.qrcode'))
            .fontSize(17)
            .fontColor([$r('app.color.on_accent')])
          Text('扫描二维码')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_accent'))
        }
      }
      .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
      .layoutWeight(1)
      .accessibilityText('扫描二维码')
      .enabled(this.loaded && !this.busy)
      .onClick(() => this.scan())
      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.plus'))
            .fontSize(17)
            .fontColor([$r('app.color.accent_text')])
          Text('手动添加')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
        }
      }
      .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
      .layoutWeight(1)
      .accessibilityText('手动添加')
      .enabled(this.loaded && !this.busy)
      .onClick(() => this.navigate(PageMode.Manual))
    }
    .width('100%')

    this.feedback()
    if (!this.loaded) {
      if (this.busy) {
        Text('正在读取账户…').fontSize(15).fontColor($r('app.color.muted'))
      } else {
        Button('重试')
          .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
          .onClick(() => this.readAccounts())
      }
    } else if (this.rows.length === 0 && this.accounts.length === 0) {
      Column({ space: 8 }) {
        Text('还没有账户')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('打开服务的两步验证设置，扫描验证器二维码，或手动输入设置密钥。')
          .fontSize(15)
          .lineHeight(22)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .cardSurface()
    } else {
      if (this.rows.length > 0 && this.filteredRows().length === 0) {
        Text('没有匹配的账户。').fontSize(15).fontColor($r('app.color.muted'))
      }
      ForEach(this.filteredRows(), (row: CodeRow) => {
        this.accountCard(row)
      }, (row: CodeRow): string => `${row.id}:${row.step}:${row.code.length}`)
    }
  }

  @Builder
  private settingsRow(title: string, subtitle: string, enabled: boolean, action: () => void) {
    Button() {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(subtitle).fontSize(13).fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(15)
          .fontColor([$r('app.color.muted')])
          .accessibilityLevel('no')
      }
      .width('100%')
    }
    .type(ButtonType.Normal)
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .padding({ top: 6, bottom: 6, left: 0, right: 0 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(10)
    .opacity(enabled && !this.busy ? 1 : 0.5)
    .enabled(enabled && !this.busy)
    .accessibilityText(title)
    .accessibilityDescription(subtitle)
    .onClick(action)
  }

  @Builder
  private settingsScreen() {
    this.pageHeader('设置')
    this.feedback()
    Column() {
      this.settingsRow('从本地导入', '选择 .h2fa 加密备份恢复账户', this.loaded, () => this.navigate(PageMode.BackupImport))
      Divider().color($r('app.color.border'))
      this.settingsRow('导出到本地', '将全部账户保存为加密备份', this.loaded && this.accounts.length > 0,
        () => this.navigate(PageMode.BackupExport))
      Divider().color($r('app.color.border'))
      this.settingsRow('从 Google Authenticator 导入', '扫描 Google 验证器的迁移二维码', this.loaded,
        () => this.navigate(PageMode.Google))
    }
    .cardSurface()

    Column() {
      this.settingsRow('隐私政策', '查看华为托管的隐私声明', true, () => this.openPrivacyPolicy())
      Divider().color($r('app.color.border'))
      this.settingsRow('撤回隐私同意', '撤回后退出应用，本机账户会保留', true, () => this.confirmPrivacyRevocation())
    }
    .cardSurface()
  }

  @Builder
  private googleScreen() {
    this.pageHeader('从 Google 导入')
    Column({ space: 8 }) {
      Text('在旧设备上打开 Google Authenticator，选择「转移账号」→「导出账号」，选中账户并生成二维码。')
        .fontSize(15)
        .lineHeight(22)
        .fontColor($r('app.color.ink'))
      Text('如果生成了多张二维码，请逐张扫描并确认导入。')
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.muted'))
    }
    .alignItems(HorizontalAlign.Start)
    .cardSurface()
    this.feedback()
    Button('扫描迁移二维码')
      .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
      .width('100%')
      .enabled(!this.busy)
      .onClick(() => this.scan(true))
  }

  @Builder
  private backupScreen(exporting: boolean) {
    this.pageHeader(exporting ? '导出到本地' : '从本地导入')
    Column({ space: 8 }) {
      Text(exporting ? '备份包含所有账户的设置密钥。请设置至少 12 个字符的密码并妥善保管，恢复时需要此密码。' :
        this.hasBackupFile ? '已选择备份文件。请输入导出时设置的密码。' :
          '选择通过本应用导出的 .h2fa 文件。输入原备份密码后，可核对账户并确认导入。')
        .fontSize(15)
        .lineHeight(22)
        .fontColor($r('app.color.ink'))
      if (!exporting) {
        Button(this.hasBackupFile ? '重新选择文件' : '选择备份文件')
          .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
          .width('100%')
          .enabled(!this.busy)
          .onClick(() => this.chooseBackup())
      }
      if (exporting || this.hasBackupFile) {
        TextInput({ placeholder: '备份密码', text: this.backupPassword })
          .formStyle()
          .type(InputType.Password)
          .maxLength(128)
          .accessibilityText('备份密码')
          .enabled(!this.busy)
          .onChange((value: string) => this.backupPassword = value)
      }
      if (exporting) {
        TextInput({ placeholder: '再次输入密码', text: this.backupConfirmation })
          .formStyle()
          .type(InputType.Password)
          .maxLength(128)
          .accessibilityText('再次输入密码')
          .enabled(!this.busy)
          .onChange((value: string) => this.backupConfirmation = value)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .cardSurface()
    this.feedback()
    if (exporting || this.hasBackupFile) {
      Button(exporting ? '选择保存位置' : '解密并继续')
        .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
        .width('100%')
        .enabled(!this.busy && this.backupPassword.length > 0 && (!exporting || this.backupConfirmation.length > 0))
        .onClick(() => {
          if (exporting) {
            this.writeBackup();
          } else {
            this.openBackup();
          }
        })
    }
  }

  @Builder
  private manualScreen() {
    this.pageHeader('手动添加')
    Column({ space: 8 }) {
      Text('服务商（选填）').fontSize(14).fontColor($r('app.color.ink'))
      TextInput({ placeholder: '例如 Google 或 Microsoft', text: this.issuer })
        .formStyle()
        .maxLength(60)
        .accessibilityText('服务商，可选')
        .onChange((value: string) => this.issuer = value)
      Text('账户名称').fontSize(14).fontColor($r('app.color.ink'))
      TextInput({ placeholder: '邮箱或便于识别的名称', text: this.name })
        .formStyle()
        .maxLength(80)
        .accessibilityText('账户名称')
        .onChange((value: string) => this.name = value)
      Text('设置密钥或设置链接').fontSize(14).fontColor($r('app.color.ink'))
      TextInput({ placeholder: 'Base32 密钥或 otpauth 链接', text: this.setupKey })
        .type(InputType.Password)
        .formStyle()
        .maxLength(16384)
        .accessibilityText('设置密钥或设置链接')
        .onChange((value: string) => this.setupKey = value)
    }
    .alignItems(HorizontalAlign.Start)
    .cardSurface()
    Text('手输密钥时使用 6 位验证码，每 30 秒刷新。设置链接会自动读取参数。')
      .fontSize(13)
      .lineHeight(20)
      .fontColor($r('app.color.muted'))
    this.feedback()
    Button(this.busy ? '正在保存…' : '继续')
      .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
      .width('100%')
      .enabled(!this.busy && this.setupKey.trim().length > 0)
      .onClick(() => this.saveManual())
  }

  @Builder
  private reviewScreen() {
    this.pageHeader('确认导入')
    if (this.reviewBatch.length > 0) {
      Text(this.reviewBatch).fontSize(15).fontColor($r('app.color.muted'))
    }
    if (this.reviewSkipped > 0) {
      Text(`${this.reviewSkipped} 个账户无法导入，可能使用计数器验证码或不支持的参数。`)
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.muted'))
    }
    if (this.reviewNames.length > 0) {
      Column({ space: 8 }) {
        ForEach(this.reviewNames, (accountName: string, index: number) => {
          Column({ space: 8 }) {
            if (index > 0) {
              Divider().color($r('app.color.border'))
            }
            Text(accountName)
              .width('100%')
              .fontSize(16)
              .fontColor($r('app.color.ink'))
          }
          .width('100%')
        }, (accountName: string, index: number): string => `${index}:${accountName}`)
      }
      .cardSurface()
    }
    this.feedback()
    if (this.reviewNames.length > 0) {
      Button(this.busy ? '正在保存…' : `导入 ${this.reviewNames.length} 个账户`)
        .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
        .width('100%')
        .enabled(!this.busy)
        .onClick(() => this.saveAccounts(this.pending))
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.privacyRevoked) {
          Text('已撤回隐私同意').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          this.feedback()
          Button('退出应用')
            .actionStyle($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
            .width('100%')
            .onClick(() => this.exitAfterPrivacyRevocation())
        } else if (this.screen === PageMode.List) {
          this.listScreen()
        } else if (this.screen === PageMode.Settings) {
          this.settingsScreen()
        } else if (this.screen === PageMode.Google) {
          this.googleScreen()
        } else if (this.screen === PageMode.BackupImport || this.screen === PageMode.BackupExport) {
          this.backupScreen(this.screen === PageMode.BackupExport)
        } else if (this.screen === PageMode.Manual) {
          this.manualScreen()
        } else if (this.screen === PageMode.Review) {
          this.reviewScreen()
        }
      }
      .padding({ left: 16, right: 16, top: 14, bottom: 20 })
      .width('100%')
      .constraintSize({ maxWidth: 600 })
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_background'))
  }
}

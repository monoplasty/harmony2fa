import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { parseGoogleMigration } from '../core/GoogleMigration';
import {
  generateTotp, manualAccount, OtpInputError, parseOtpUri, secondsRemaining, totpStep, TotpAccount
} from '../core/Otp';
import { addAccount, loadAccounts, removeAccount, StoredAccount } from '../platform/AccountStore';
import { copyCode, decodeUtf8, signHmac } from '../platform/DeviceOtp';

enum PageMode {
  List,
  Manual,
  Review,
  Privacy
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
  .height(48)
  .backgroundColor($r('app.color.page_background'))
  .fontColor($r('app.color.ink'))
  .placeholderColor($r('app.color.muted'))
  .borderRadius(12)
  .enableAutoFill(false)
}

@Styles
function cardSurface() {
  .width('100%')
  .padding(16)
  .backgroundColor($r('app.color.surface'))
  .border({ width: 1, color: $r('app.color.border') })
  .borderRadius(18)
}

@Entry
@Component
struct Index {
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
  @State private reviewNames: string[] = [];
  @State private reviewSkipped: number = 0;
  @State private reviewBatch: string = '';

  private accounts: StoredAccount[] = [];
  private pending: TotpAccount[] = [];
  private codeCache = new Map<string, CodeRow>();
  private timer: number = -1;
  private visible: boolean = false;
  private refreshing: boolean = false;
  private revision: number = 0;

  onPageShow(): void {
    this.visible = true;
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
    this.revision++;
    this.rows = [];
    this.codeCache.clear();
    this.setupKey = '';
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  aboutToDisappear(): void {
    this.onPageHide();
  }

  onBackPress(): boolean {
    if (this.screen === PageMode.List) {
      return false;
    }
    if (!this.busy) {
      this.showList();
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
    if (this.busy) {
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

  private showList(): void {
    this.issuer = '';
    this.name = '';
    this.setupKey = '';
    this.pending = [];
    this.reviewNames = [];
    this.reviewSkipped = 0;
    this.reviewBatch = '';
    this.error = '';
    this.screen = PageMode.List;
    this.tick();
  }

  private showManual(): void {
    this.notice = '';
    this.error = '';
    this.screen = PageMode.Manual;
  }

  private reviewUri(input: string): void {
    this.reviewSkipped = 0;
    this.reviewBatch = '';
    if (/^otpauth-migration:/i.test(input)) {
      const result = parseGoogleMigration(input, decodeUtf8);
      this.pending = result.accounts;
      this.reviewSkipped = result.skipped;
      if (result.pages > 1) {
        this.reviewBatch = `此二维码为第 ${result.page}/${result.pages} 张。请逐张扫描迁移码。`;
      }
    } else {
      this.pending = [parseOtpUri(input)];
    }

    this.reviewNames = this.pending.map((account: TotpAccount): string =>
      account.issuer ? `${account.issuer} · ${account.name}` : account.name);
    this.error = '';
    this.setupKey = '';
    this.screen = PageMode.Review;
  }

  private async scan(): Promise<void> {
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
      this.reviewUri(result.originalValue.trim());
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
      } else if ((error as BusinessError).code !== 1000500002) {
        this.error = '无法完成扫码。你也可以手动输入设置密钥。';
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
    this.showList();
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
    Row({ space: 12 }) {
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
      .onClick(() => this.showList())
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
    if (this.notice.length > 0 && this.screen === PageMode.List) {
      Text(this.notice)
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.accent_text'))
        .width('100%')
    }
  }

  @Builder
  private accountCard(row: CodeRow) {
    Column({ space: 8 }) {
      Column({ space: 4 }) {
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
    Row({ space: 12 }) {
      Image($r('app.media.start_icon'))
        .width(44)
        .height(44)
        .backgroundColor($r('app.color.accent'))
        .borderRadius(12)
        .accessibilityLevel('no')
      Column({ space: 2 }) {
        Text('验证码')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('离线两步验证')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Button('隐私')
        .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
        .enabled(!this.busy)
        .onClick(() => {
          this.error = '';
          this.screen = PageMode.Privacy;
        })
    }
    .width('100%')

    Row({ space: 10 }) {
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
      .actionStyle($r('app.color.accent'), $r('app.color.on_accent'), 48)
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
      .actionStyle($r('app.color.accent_soft'), $r('app.color.accent_text'), 48)
      .layoutWeight(1)
      .accessibilityText('手动添加')
      .enabled(this.loaded && !this.busy)
      .onClick(() => this.showManual())
    }
    .width('100%')

    this.feedback()
    if (!this.loaded) {
      if (this.busy) {
        Text('正在读取账户…').fontSize(15).fontColor($r('app.color.muted'))
      } else {
        Button('重试').height(44).onClick(() => this.readAccounts())
      }
    } else if (this.accounts.length === 0) {
      Column({ space: 10 }) {
        Text('还没有账户')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('打开服务的两步验证设置，扫描验证器二维码，或手动输入设置密钥。')
          .fontSize(15)
          .lineHeight(24)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .cardSurface()
    } else {
      if (this.accounts.length > 1) {
        Search({ placeholder: '搜索服务商或账户', value: this.search })
          .width('100%')
          .height(46)
          .backgroundColor($r('app.color.surface'))
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.muted'))
          .textFont({ size: 15 })
          .accessibilityText('搜索服务商或账户')
          .onChange((value: string) => this.search = value)
      }
      if (this.rows.length > 0 && this.filteredRows().length === 0) {
        Text('没有匹配的账户。').fontSize(15).fontColor($r('app.color.muted'))
      }
      ForEach(this.filteredRows(), (row: CodeRow) => {
        this.accountCard(row)
      }, (row: CodeRow): string => `${row.id}:${row.step}:${row.code.length}`)
    }
  }

  @Builder
  private manualScreen() {
    this.pageHeader('手动添加')
    Column({ space: 10 }) {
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
      .actionStyle($r('app.color.accent'), $r('app.color.on_accent'), 48)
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
      Column({ space: 12 }) {
        ForEach(this.reviewNames, (accountName: string, index: number) => {
          Column({ space: 12 }) {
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
        .actionStyle($r('app.color.accent'), $r('app.color.on_accent'), 48)
        .width('100%')
        .enabled(!this.busy)
        .onClick(() => this.saveAccounts(this.pending))
    }
  }

  @Builder
  private privacySection(title: string, body: string) {
    Column({ space: 6 }) {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text(body)
        .fontSize(14)
        .lineHeight(22)
        .fontColor($r('app.color.muted'))
        .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  private privacyScreen() {
    this.pageHeader('隐私与数据')
    Column({ space: 14 }) {
      this.privacySection('本机存储',
        '账户名称、服务商和设置密钥保存在本机的系统安全存储里。应用在设备上计算验证码，应用本身没有账户登录、联网或云同步功能。')
      Divider().color($r('app.color.border'))
      this.privacySection('扫码和复制',
        '扫码和选择照片由系统扫码界面完成。点击复制时，应用会把本次验证码写入系统剪贴板。')
      Divider().color($r('app.color.border'))
      this.privacySection('删除账户',
        '删除账户会移除对应的本地设置密钥。卸载应用也会清除这些数据。请在原服务保存恢复码或启用另一种验证方式。')
    }
    .cardSurface()
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        if (this.screen === PageMode.List) {
          this.listScreen()
        } else if (this.screen === PageMode.Manual) {
          this.manualScreen()
        } else if (this.screen === PageMode.Review) {
          this.reviewScreen()
        } else {
          this.privacyScreen()
        }
      }
      .padding({ left: 20, right: 20, top: 22, bottom: 28 })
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

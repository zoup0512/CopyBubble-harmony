import { promptAction } from '@kit.ArkUI';
import { common, Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ClipItem, ClipType } from '../model/ClipItem';
import { ClipStore } from '../manager/ClipStore';
import { ClipboardKit } from '../manager/ClipboardKit';
import { ImageStore } from '../manager/ImageStore';
import { OcrEngine } from '../utils/OcrEngine';
import { Theme } from '../common/Theme';
import { ActionRowParam } from '../common/UiModels';
import { TimeUtil } from '../utils/TimeUtil';
import { TypeDetector } from '../utils/TypeDetector';
import { I18n } from '../common/I18n';

const TAG: string = 'CopyBubble/Detail';
const DOMAIN: number = 0x1001;

@Component
export struct DetailPage {
  @Consume('nav') pathStack: NavPathStack;
  @StorageLink('topInset') topInset: number = 0;
  // 系统深浅色切换时重绘（Theme 色板按此取色）
  @StorageProp(Theme.KEY_DARK_MODE) darkMode: boolean = false;
  itemId: string = '';

  @State private item: ClipItem | null = null;
  @State private editing: boolean = false;
  @State private draft: string = '';
  @State private ocrRunning: boolean = false;

  private store: ClipStore = ClipStore.getInstance();

  aboutToAppear(): void {
    this.item = this.store.getById(this.itemId);
    if (this.item !== null) {
      this.draft = this.item.content;
    }
  }

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        this.Bar()
        if (this.item === null) {
          Column() {
            Text(I18n.t('detail_gone'))
              .fontSize(14)
              .fontColor(Theme.TEXT_2)
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 14 }) {
              this.MetaRow()
              this.ContentBox()
              this.QuickActions()
              this.DangerZone()
            }
            .padding({ left: Theme.PAGE_PAD, right: Theme.PAGE_PAD, bottom: 40 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .align(Alignment.TopStart)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.PAGE_BG)
    }
    .hideTitleBar(true)
    .backgroundColor(Theme.PAGE_BG)
  }

  // ---------- UI 片段 ----------

  @Builder
  Bar() {
    Row({ space: 8 }) {
      Text('‹')
        .fontSize(28)
        .fontColor(Theme.TEXT_1)
        .width(40)
        .height(40)
        .textAlign(TextAlign.Center)
        .onClick(() => this.pathStack.pop())

      Text(I18n.t('detail_title'))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.TEXT_1)
        .layoutWeight(1)

      if (this.item !== null && this.item.type !== ClipType.IMAGE) {
        Text(this.editing ? I18n.t('btn_done') : I18n.t('btn_edit'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.BRAND)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .onClick(() => this.toggleEdit())
      }
    }
    .width('100%')
    .padding({ left: 8, right: 12, top: this.topInset + 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  MetaRow() {
    if (this.item !== null) {
      Row({ space: 8 }) {
        Text(`${Theme.styleOf(this.item.type).glyph} ${Theme.styleOf(this.item.type).label}`)
          .fontSize(12)
          .fontColor(Theme.styleOf(this.item.type).tint)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(Theme.styleOf(this.item.type).wash)
          .borderRadius(Theme.RADIUS_CHIP)

        Text(I18n.f('char_count', `${this.displayCharCount()}`))
          .fontSize(12)
          .fontColor(Theme.TEXT_2)

        Blank()

        Text(this.item.pinned ? I18n.t('pinned_badge') : I18n.t('pin_badge'))
          .fontSize(12)
          .fontColor(this.item.pinned ? Theme.PIN : Theme.TEXT_2)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(Theme.CARD_BG)
          .borderRadius(Theme.RADIUS_CHIP)
          .onClick(() => this.doPin())
      }
      .width('100%')
      .margin({ top: 4 })
    }
  }

  @Builder
  ContentBox() {
    if (this.item !== null) {
      Column({ space: 10 }) {
        if (this.editing) {
          TextArea({ text: this.draft })
            .fontSize(15)
            .lineHeight(24)
            .fontColor(Theme.TEXT_1)
            .constraintSize({ minHeight: 160 })
            .backgroundColor(Theme.INPUT_BG)
            .borderRadius(12)
            .padding(12)
            .onChange((v: string) => { this.draft = v; })
        } else if (this.item.type === ClipType.IMAGE) {
          Column({ space: 12 }) {
            Image(ImageStore.getInstance().fileUriOf(this.item.imageUri))
              .width('100%')
              .constraintSize({ maxHeight: 360 })
              .objectFit(ImageFit.Contain)
              .borderRadius(12)
              .draggable(false)

            if (this.item.ocrText.length > 0) {
              Column({ space: 6 }) {
                Text(I18n.t('ocr_text_title'))
                  .fontSize(11)
                  .fontColor(Theme.TEXT_3)
                Text(this.item.ocrText)
                  .fontSize(15)
                  .lineHeight(24)
                  .fontColor(Theme.TEXT_1)
                  .width('100%')
                  .textAlign(TextAlign.Start)
                  .copyOption(CopyOptions.LocalDevice)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
        } else {
          Text(this.item.content)
            .fontSize(15)
            .lineHeight(24)
            .fontColor(Theme.TEXT_1)
            .width('100%')
            .textAlign(TextAlign.Start)
            .copyOption(CopyOptions.LocalDevice)
        }

        Divider().color(Theme.DIVIDER)

        Row() {
          Text(I18n.f('collected_at', TimeUtil.full(this.item.createTime)))
            .fontSize(11)
            .fontColor(Theme.TEXT_3)
          Blank()
          Text(this.item.source)
            .fontSize(11)
            .fontColor(Theme.TEXT_3)
        }
        .width('100%')
      }
      .width('100%')
      .padding(16)
      .backgroundColor(Theme.CARD_BG)
      .borderRadius({ topLeft: 20, topRight: 20, bottomRight: 20, bottomLeft: 6 })
    }
  }

  @Builder
  QuickActions() {
    if (this.item !== null) {
      Column({ space: 8 }) {
        if (this.item.type === ClipType.IMAGE) {
          this.OcrRow()
          if (this.item.ocrText.trim().length > 0) {
            this.ActionRow({
              title: I18n.t('ocr_copy_text'),
              sub: I18n.f('ocr_chars', `${this.item.ocrText.length}`),
              color: Theme.BRAND,
              action: () => this.copyOcrText()
            })
            this.ActionRow({
              title: I18n.t('ocr_save_as_text'),
              sub: I18n.t('source_ocr'),
              color: '#0F9D8F',
              action: () => this.saveOcrAsText()
            })
          }
        } else {
          this.ActionRow({
            title: I18n.t('action_copy_all'),
            sub: I18n.t('action_copy_all_sub'),
            color: Theme.BRAND,
            action: () => this.doCopy()
          })

          if (this.item.type === ClipType.LINK) {
            this.ActionRow({
              title: I18n.t('action_open_browser'),
              sub: TypeDetector.extractUrl(this.item.content),
              color: '#0F9D8F',
              action: () => this.openUri(this.linkTarget())
            })
          }
          if (this.item.type === ClipType.PHONE) {
            this.ActionRow({
              title: I18n.t('action_dial'),
              sub: this.item.content,
              color: '#D97706',
              action: () => this.openUri(this.telTarget())
            })
          }
          if (this.item.type === ClipType.EMAIL) {
            this.ActionRow({
              title: I18n.t('action_email'),
              sub: this.item.content,
              color: '#DB2777',
              action: () => this.openUri(this.mailTarget())
            })
          }
          if (this.item.type === ClipType.CODE) {
            this.ActionRow({
              title: I18n.t('action_copy_code'),
              sub: TypeDetector.extractCode(this.item.content),
              color: '#7A5CE8',
              action: () => this.copyCode()
            })
          }

          this.ActionRow({
            title: I18n.t('action_share'),
            sub: I18n.t('action_share_sub'),
            color: Theme.TEXT_2,
            action: () => this.doShare()
          })
        }
      }
      .width('100%')
    }
  }

  /** 图片条目的识别动作行：未识别/识别中/已识别（可重跑）三态 */
  @Builder
  OcrRow() {
    Row({ space: 12 }) {
      if (this.ocrRunning) {
        LoadingProgress()
          .width(18)
          .height(18)
          .color(Theme.BRAND)
      }
      Column({ space: 2 }) {
        Text(this.ocrRunning
          ? I18n.t('ocr_recognizing')
          : (this.item !== null && this.item.ocrText.length > 0
            ? I18n.t('ocr_rerun')
            : I18n.t('ocr_action')))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.BRAND)
        Text(this.item !== null && this.item.ocrText.length > 0
          ? I18n.f('ocr_chars', `${this.item.ocrText.length}`)
          : I18n.t('ocr_action_sub'))
          .fontSize(12)
          .fontColor(Theme.TEXT_3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (!this.ocrRunning) {
        Text('›')
          .fontSize(18)
          .fontColor(Theme.TEXT_3)
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(Theme.CARD_BG)
    .borderRadius(16)
    .onClick(() => this.runOcr())
  }

  @Builder
  ActionRow($$: ActionRowParam) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text($$.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($$.color)
        if ($$.sub.length > 0) {
          Text($$.sub)
            .fontSize(12)
            .fontColor(Theme.TEXT_3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›')
        .fontSize(18)
        .fontColor(Theme.TEXT_3)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(Theme.CARD_BG)
    .borderRadius(16)
    .onClick(() => $$.action())
  }

  @Builder
  DangerZone() {
    Text(I18n.t('delete_record'))
      .fontSize(14)
      .fontColor(Theme.DANGER)
      .width('100%')
      .textAlign(TextAlign.Center)
      .padding({ top: 14, bottom: 14 })
      .backgroundColor(Theme.DANGER_CHIP_BG)
      .borderRadius(16)
      .margin({ top: 6 })
      .onClick(() => this.confirmDelete())
  }

  // ---------- 行为 ----------

  /** 轻提示：走 UIContext 避免弃用告警，失败静默降级 */
  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `toast failed ${err.code}`);
    }
  }

  /** 字数徽标：图片条目正文为空，用 OCR 文字长度 */
  private displayCharCount(): number {
    if (this.item === null) {
      return 0;
    }
    return this.item.type === ClipType.IMAGE ? this.item.ocrText.length : this.item.charCount;
  }

  private async runOcr(): Promise<void> {
    if (this.item === null || this.item.type !== ClipType.IMAGE || this.ocrRunning) {
      return;
    }
    if (this.item.imageUri.length === 0) {
      return;
    }
    this.ocrRunning = true;
    try {
      const pm = await ImageStore.getInstance().decode(
        ImageStore.getInstance().abs(this.item.imageUri), 4096);
      if (pm === null) {
        promptAction.showToast({ message: I18n.t('ocr_failed') });
        return;
      }
      try {
        const text: string = await OcrEngine.getInstance().recognize(pm);
        await this.store.setOcrText(this.item.id, text);
        this.item = this.store.getById(this.itemId);
        promptAction.showToast({
          message: text.length > 0
            ? I18n.f('ocr_chars', `${text.length}`)
            : I18n.t('ocr_no_text')
        });
      } finally {
        pm.release();
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `ocr failed ${err.code} ${err.message}`);
      promptAction.showToast({ message: I18n.t('ocr_failed') });
    } finally {
      this.ocrRunning = false;
    }
  }

  private async copyOcrText(): Promise<void> {
    if (this.item === null) {
      return;
    }
    await this.copyText(this.item.ocrText);
  }

  private async saveOcrAsText(): Promise<void> {
    if (this.item === null || this.item.ocrText.trim().length === 0) {
      return;
    }
    const added: ClipItem | null = await this.store.add(this.item.ocrText, I18n.t('source_ocr'));
    promptAction.showToast({
      message: added !== null ? I18n.t('toast_saved') : I18n.t('toast_already_exists')
    });
  }

  private async toggleEdit(): Promise<void> {
    if (this.editing) {
      if (this.item !== null && this.draft.trim().length > 0) {
        await this.store.update(this.item.id, this.draft);
        this.item = this.store.getById(this.itemId);
      }
      this.editing = false;
      this.toast(I18n.t('toast_saved'));
    } else {
      this.editing = true;
    }
  }

  private linkTarget(): string {
    return this.item === null ? '' : TypeDetector.extractUrl(this.item.content);
  }

  private telTarget(): string {
    return this.item === null ? '' : `tel:${this.item.content.replace(/[\s-]/g, '')}`;
  }

  private mailTarget(): string {
    return this.item === null ? '' : `mailto:${this.item.content}`;
  }

  private async copyCode(): Promise<void> {
    if (this.item === null) {
      return;
    }
    await this.copyText(TypeDetector.extractCode(this.item.content));
  }

  private async doPin(): Promise<void> {
    if (this.item === null) {
      return;
    }
    await this.store.togglePin(this.item.id);
    this.item = this.store.getById(this.itemId);
  }

  private async doCopy(): Promise<void> {
    if (this.item === null) {
      return;
    }
    await this.copyText(this.item.content);
    await this.store.markUsed(this.item.id);
  }

  private async copyText(text: string): Promise<void> {
    if (text.length === 0) {
      this.toast(I18n.t('toast_no_copy_content'));
      return;
    }
    const ok: boolean = await ClipboardKit.write(text);
    this.toast(ok ? I18n.t('toast_copied') : I18n.t('toast_copy_failed'));
  }

  private openUri(uri: string): void {
    if (uri.length === 0) {
      this.toast(I18n.t('toast_no_uri'));
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const want: Want = { action: 'ohos.want.action.viewData', uri: uri };
    ctx.startAbility(want).catch((e: BusinessError) => {
      hilog.error(DOMAIN, TAG, `startAbility failed ${e.code}`);
      this.toast(I18n.t('toast_no_app_open'));
    });
  }

  private doShare(): void {
    if (this.item === null) {
      return;
    }
    try {
      const data: systemShare.SharedData = new systemShare.SharedData({
        utd: utd.UniformDataType.PLAIN_TEXT,
        content: this.item.content
      });
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      controller.show(ctx, {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DETAIL
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `share failed ${err.code}`);
      this.toast(I18n.t('toast_share_failed'));
    }
  }

  private confirmDelete(): void {
    try {
      this.getUIContext().getPromptAction().showDialog({
        title: I18n.t('delete_record'),
        message: I18n.t('delete_confirm_msg'),
        buttons: [
          { text: I18n.t('btn_cancel'), color: Theme.TEXT_2 },
          { text: I18n.t('btn_delete'), color: Theme.DANGER }
        ]
      }).then(async (res: promptAction.ShowDialogSuccessResponse) => {
        if (res.index === 1 && this.item !== null) {
          await this.store.remove(this.item.id);
          this.pathStack.pop();
        }
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `confirmDelete failed ${err.code}`);
    }
  }
}

import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { vibrator } from '@kit.SensorServiceKit';
import { StorageManager } from './StorageManager';
import { ImageStore } from './ImageStore';
import { Const } from '../common/Theme';

const TAG: string = 'CopyBubble/Clipboard';
const DOMAIN: number = 0x1001;
const PERM: Permissions = 'ohos.permission.READ_PASTEBOARD';

export type ClipboardChange = () => void;

/** 一条图片回环记录：echoRel 是写回的图再被收录时会落盘的相对路径，srcRel 是源记录的相对路径 */
class ImageEcho {
  echoRel: string = '';
  srcRel: string = '';

  constructor(echoRel: string, srcRel: string) {
    this.echoRel = echoRel;
    this.srcRel = srcRel;
  }
}

/**
 * 系统剪贴板封装。
 *
 * 读取剪贴板需要 ohos.permission.READ_PASTEBOARD（user_grant）。授权后 read()
 * 可在应用前台时直接拿到内容；未授权时由 read() 自身静默兜底，调用方另可走
 * PasteButton 安全控件路径（点击即视为临时授权）。
 */
export class ClipboardKit {
  private static listener: ClipboardChange | null = null;
  private static hooked: boolean = false;
  /** 最近写回剪贴板的图片回环记录，收录时据此识别「自己写回的图」 */
  private static imageEchoes: ImageEcho[] = [];
  private static readonly ECHO_LIMIT: number = 8;

  /** 剪贴板读取权限是否已授予。READ_PASTEBOARD 是 user_grant 权限。 */
  static hasPermission(): boolean {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const tokenId: number = info.appInfo.accessTokenId;
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(tokenId, PERM) ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'check clipboard permission failed');
      return false;
    }
  }

  /**
   * 拉起系统授权弹窗请求剪贴板读取权限。已授权直接返回 true。
   * 调用方负责用偏好位控制弹窗频次（避免每次冷启动都打扰用户）。
   * 返回是否已授权（用户拒绝或出错则 false）。
   */
  static async requestPermission(context: common.UIAbilityContext): Promise<boolean> {
    if (ClipboardKit.hasPermission()) {
      return true;
    }
    try {
      const res = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, [PERM]);
      const granted: boolean = res.authResults.length > 0 &&
        res.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      hilog.info(DOMAIN, TAG, `request clipboard permission granted=${granted}`);
      return granted;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `request clipboard permission failed ${err.code} ${err.message}`);
      return false;
    }
  }

  /** 写入剪贴板 */
  static async write(text: string): Promise<boolean> {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      ClipboardKit.tick();
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `write failed ${err.code} ${err.message}`);
      return false;
    }
  }

  /** 读取剪贴板纯文本，无内容或被系统拒绝时返回空串 */
  static async read(): Promise<string> {
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      const has: boolean = await board.hasData();
      if (!has) {
        return '';
      }
      const data: pasteboard.PasteData = await board.getData();
      const text: string = data.getPrimaryText();
      return text !== undefined && text !== null ? text : '';
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `read blocked or empty ${err.code}`);
      return '';
    }
  }

  /** 读取剪贴板图片（主内容是 pixelMap 时），否则返回 null */
  static async readImage(): Promise<image.PixelMap | null> {
    try {
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      const has: boolean = await board.hasData();
      if (!has) {
        return null;
      }
      const data: pasteboard.PasteData = await board.getData();
      const pm: image.PixelMap | undefined = data.getPrimaryPixelMap();
      return pm !== undefined && pm !== null ? pm : null;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `readImage blocked or empty ${err.code}`);
      return null;
    }
  }

  /** 把一张图片写回系统剪贴板 */
  static async writeImage(pm: image.PixelMap): Promise<boolean> {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pm);
      await pasteboard.getSystemPasteboard().setData(data);
      ClipboardKit.tick();
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `writeImage failed ${err.code} ${err.message}`);
      return false;
    }
  }

  /**
   * 从文件（file:// URI 或绝对路径）解码图片并写回剪贴板。
   * 自己写回的图随后会被收录管线重新编码，字节指纹与原文件名对不上，
   * 这里先用同一套编码参数预计算回环指纹并登记，收录时据此跳过重复添加。
   */
  static async writeImageFromUri(uri: string): Promise<boolean> {
    const pm: image.PixelMap | null = await ImageStore.getInstance().decode(uri, 4096);
    if (pm === null) {
      return false;
    }
    const loopPrint: string = await ImageStore.getInstance().probeFingerprint(pm);
    const ok: boolean = await ClipboardKit.writeImage(pm);
    pm.release();
    if (ok) {
      const echoRel: string = ImageStore.getInstance().relOfPrint(loopPrint);
      ClipboardKit.rememberImageEcho(echoRel, ImageStore.getInstance().relOfUri(uri));
    }
    return ok;
  }

  private static rememberImageEcho(echoRel: string, srcRel: string): void {
    if (echoRel.length === 0) {
      return;
    }
    ClipboardKit.imageEchoes =
      ClipboardKit.imageEchoes.filter((e: ImageEcho) => e.echoRel !== echoRel);
    ClipboardKit.imageEchoes.push(new ImageEcho(echoRel, srcRel));
    if (ClipboardKit.imageEchoes.length > ClipboardKit.ECHO_LIMIT) {
      ClipboardKit.imageEchoes.shift();
    }
  }

  /** 收录管线落盘得到的相对路径若命中回环记录，返回源记录的相对路径；否则返回 null */
  static imageEchoRel(rel: string): string | null {
    const hit: ImageEcho | undefined =
      ClipboardKit.imageEchoes.find((e: ImageEcho) => e.echoRel === rel);
    return hit !== undefined ? hit.srcRel : null;
  }

  /** 订阅剪贴板变化（仅前台有效） */
  static observe(fn: ClipboardChange): void {
    ClipboardKit.listener = fn;
    if (ClipboardKit.hooked) {
      return;
    }
    try {
      pasteboard.getSystemPasteboard().on('update', () => {
        if (ClipboardKit.listener !== null) {
          ClipboardKit.listener();
        }
      });
      ClipboardKit.hooked = true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `observe failed ${err.code} ${err.message}`);
    }
  }

  static unobserve(): void {
    if (!ClipboardKit.hooked) {
      return;
    }
    try {
      pasteboard.getSystemPasteboard().off('update');
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'unobserve failed');
    }
    ClipboardKit.hooked = false;
    ClipboardKit.listener = null;
  }

  /** 复制成功的轻震动反馈 */
  private static tick(): void {
    const on: boolean = StorageManager.getInstance().getBool(Const.KEY_HAPTIC, true);
    if (!on) {
      return;
    }
    try {
      // 用 time 模式而非 preset：preset 的 effectId 兼容性差（实测某真机报
      // 14600101 / nodict，haptic.clock.timer 不在设备字典里），time 模式几乎所有设备都支持。
      vibrator.startVibration(
        { type: 'time', duration: 20 },
        { usage: 'touch' }
      ).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, `vibrate rejected ${e.code}`);
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `vibrate unavailable ${err.code}`);
    }
  }
}

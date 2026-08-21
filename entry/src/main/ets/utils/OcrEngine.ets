/**
 * OcrEngine.ets
 * Core Vision Kit 文字识别封装：端侧、离线、无需权限声明。
 *
 * - init() 加载模型有可感知耗时，宿主应在启动时调 warmUp() 预热；
 * - 识别任务内部排队串行执行，规避引擎的并发/频率限制；
 * - 输入图超出引擎支持边长时先原地等比缩小（scale 是原地修改）。
 */
import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'CopyBubble/Ocr';
const DOMAIN: number = 0x1001;

/** 引擎支持的输入图最大边长，超过先缩小（约束规避 + 提速） */
const MAX_SIDE: number = 4096;

export class OcrEngine {
  private static instance: OcrEngine | null = null;

  /** init 的重入保护：预热与首次识别共用同一个进行中的 Promise */
  private initPromise: Promise<boolean> | null = null;
  /** 识别任务串行链（只关心顺序不关心值）：前一个失败不阻断后续 */
  private chain: Promise<void> = Promise.resolve();

  static getInstance(): OcrEngine {
    if (OcrEngine.instance === null) {
      OcrEngine.instance = new OcrEngine();
    }
    return OcrEngine.instance;
  }

  /** 启动预热：加载识别模型。失败静默，首次识别时会再尝试 init。 */
  warmUp(): void {
    this.ensureReady().catch((): void => {});
  }

  /**
   * 识别一张图里的文字，返回全文（去首尾空白，可能为空串）。
   * 引擎不可用或识别出错时抛出，调用方负责 toast。
   */
  recognize(pm: image.PixelMap): Promise<string> {
    const task = async (): Promise<string> => {
      const ok: boolean = await this.ensureReady();
      if (!ok) {
        throw new Error('ocr engine init failed');
      }
      await this.fitSize(pm);
      const info: textRecognition.VisionInfo = { pixelMap: pm };
      const config: textRecognition.TextRecognitionConfiguration = {
        // 剪贴板截图基本是正向的，关掉方向检测换识别提速
        isDirectionDetectionSupported: false
      };
      const result: textRecognition.TextRecognitionResult =
        await textRecognition.recognizeText(info, config);
      return result.value.trim();
    };
    const next: Promise<string> = this.chain.then(task, task);
    this.chain = next.then((): void => {}, (): void => {});
    return next;
  }

  /** 保证引擎就绪。失败时清空缓存让下次重试，而不是永久判死。 */
  private ensureReady(): Promise<boolean> {
    if (this.initPromise === null) {
      this.initPromise = textRecognition.init().catch((e: BusinessError): boolean => {
        hilog.warn(DOMAIN, TAG, `ocr init failed ${e.code} ${e.message}`);
        this.initPromise = null;
        return false;
      });
    }
    return this.initPromise;
  }

  /** 超限图原地等比缩小；失败不阻断识别（让引擎自己报参数错误） */
  private async fitSize(pm: image.PixelMap): Promise<void> {
    try {
      const info: image.ImageInfo = await pm.getImageInfo();
      const max: number = Math.max(info.size.width, info.size.height);
      if (max > MAX_SIDE) {
        const ratio: number = MAX_SIDE / max;
        await pm.scale(ratio, ratio);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `fitSize skipped ${err.code}`);
    }
  }
}

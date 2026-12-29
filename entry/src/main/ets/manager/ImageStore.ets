/**
 * ImageStore.ets
 * 图片剪贴项的落盘仓库：图片存 filesDir/clips/<指纹>.jpg，JSON 里只存相对路径。
 *
 * - 文件名即内容指纹（编码字节 FNV 哈希 + 长度）：同一张图重复收录天然去重，
 *   落盘也直接跳过；
 * - decode() 按目标边长解码降采样（解码期缩放比解码后再缩省一次全量像素拷贝）；
 * - save() 会原地缩小传入的 PixelMap 到存储上限内，调用方此后不要复用该图。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'CopyBubble/ImageStore';
const DOMAIN: number = 0x1001;

const DIR: string = 'clips';
/** 落盘最大边长：面板/详情展示足够，控制沙箱占用 */
const STORE_MAX_SIDE: number = 1600;
const JPEG_QUALITY: number = 80;

export class ImageStore {
  private static instance: ImageStore | null = null;
  private baseDir: string = '';

  static getInstance(): ImageStore {
    if (ImageStore.instance === null) {
      ImageStore.instance = new ImageStore();
    }
    return ImageStore.instance;
  }

  /** EntryAbility 启动时调一次，建立 clips 目录 */
  init(context: common.UIAbilityContext): void {
    if (this.baseDir.length > 0) {
      return;
    }
    this.baseDir = context.filesDir;
    try {
      fs.mkdirSync(`${this.baseDir}/${DIR}`, true);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `mkdir skipped ${err.code} ${err.message}`);
    }
  }

  ready(): boolean {
    return this.baseDir.length > 0;
  }

  /** 相对路径转绝对路径 */
  abs(rel: string): string {
    return `${this.baseDir}/${rel}`;
  }

  /** 相对路径转 file:// URI（Image 组件渲染用） */
  fileUriOf(rel: string): string {
    return fileUri.getUriFromPath(this.abs(rel));
  }

  /**
   * 解码一张图为 PixelMap，超过 maxSide 时解码期等比降采样。
   * 接受绝对路径或 file:// / media URI。失败返回 null。
   */
  async decode(pathOrUri: string, maxSide: number): Promise<image.PixelMap | null> {
    if (pathOrUri.length === 0) {
      return null;
    }
    let file: fs.File;
    try {
      file = await fs.open(pathOrUri, fs.OpenMode.READ_ONLY);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `open failed ${err.code} ${err.message}`);
      return null;
    }
    try {
      const src: image.ImageSource = image.createImageSource(file.fd);
      let opts: image.DecodingOptions = {};
      try {
        const info: image.ImageInfo = await src.getImageInfo();
        const w: number = info.size.width;
        const h: number = info.size.height;
        const max: number = Math.max(w, h);
        if (max > maxSide && max > 0) {
          const ratio: number = maxSide / max;
          const sz: image.Size = {
            width: Math.max(1, Math.round(w * ratio)),
            height: Math.max(1, Math.round(h * ratio))
          };
          opts = { desiredSize: sz };
        }
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        hilog.warn(DOMAIN, TAG, `probe size skipped ${err.code}`);
      }
      const pm: image.PixelMap = await src.createPixelMap(opts);
      src.release();
      return pm;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `decode failed ${err.code} ${err.message}`);
      return null;
    } finally {
      await fs.close(file);
    }
  }

  /**
   * 把一张图存进仓库：原地缩到存储上限内 → JPEG 编码 → 指纹命名落盘。
   * @returns 相对路径（clips/xxx.jpg）；未初始化或失败返回空串
   */
  async save(pm: image.PixelMap): Promise<string> {
    if (!this.ready()) {
      return '';
    }
    try {
      const info: image.ImageInfo = await pm.getImageInfo();
      const max: number = Math.max(info.size.width, info.size.height);
      if (max > STORE_MAX_SIDE) {
        const ratio: number = STORE_MAX_SIDE / max;
        await pm.scale(ratio, ratio);
      }
      const packer: image.ImagePacker = image.createImagePacker();
      const buf: ArrayBuffer = await ImageStore.encodeJpeg(packer, pm);
      packer.release();
      const rel: string = `${DIR}/${ImageStore.fingerprint(buf)}.jpg`;
      const abs: string = this.abs(rel);
      if (!ImageStore.exists(abs)) {
        const out: fs.File = fs.openSync(
          abs, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(out.fd, buf);
        fs.closeSync(out);
      }
      return rel;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.error(DOMAIN, TAG, `save failed ${err.code} ${err.message}`);
      return '';
    }
  }

  /** 删除条目关联的图片文件（记录删除时调用，文件不在了就静默） */
  remove(rel: string): void {
    if (rel.length === 0 || !this.ready()) {
      return;
    }
    const abs: string = this.abs(rel);
    if (ImageStore.exists(abs)) {
      try {
        fs.unlinkSync(abs);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        hilog.warn(DOMAIN, TAG, `unlink failed ${err.code} ${err.message}`);
      }
    }
  }

  /**
   * 只算指纹不落盘：一张图经收录管线（save）编码后会得到什么指纹。
   * 写回剪贴板前用它预计算「回环指纹」——解码→重编码的字节与原文件不同，
   * 原文件名对不上，只有同一套编码参数算出的值才匹配。
   * 传入的图必须在存储上限内（save 不会再触发缩放）。
   */
  async probeFingerprint(pm: image.PixelMap): Promise<string> {
    try {
      const packer: image.ImagePacker = image.createImagePacker();
      const buf: ArrayBuffer = await ImageStore.encodeJpeg(packer, pm);
      packer.release();
      return ImageStore.fingerprint(buf);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(DOMAIN, TAG, `probe fingerprint failed ${err.code} ${err.message}`);
      return '';
    }
  }

  /** 从 file:// URI 或路径取文件名部分，拼回仓库相对路径 */
  relOfUri(uri: string): string {
    const idx: number = uri.lastIndexOf('/');
    const name: string = idx >= 0 ? uri.substring(idx + 1) : uri;
    return name.length > 0 ? `${DIR}/${name}` : '';
  }

  /** 指纹转相对路径（与 save 的落盘命名规则一致） */
  relOfPrint(print: string): string {
    return print.length > 0 ? `${DIR}/${print}.jpg` : '';
  }

  /** save 与 probeFingerprint 共用的编码入口，参数必须保持一致，否则指纹对不上 */
  private static async encodeJpeg(packer: image.ImagePacker, pm: image.PixelMap): Promise<ArrayBuffer> {
    return packer.packToData(pm, {
      format: 'image/jpeg',
      quality: JPEG_QUALITY
    });
  }

  private static exists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  /** 编码字节的 FNV-1a 哈希 + 字节长度，作文件名与去重指纹 */
  private static fingerprint(buf: ArrayBuffer): string {
    const bytes: Uint8Array = new Uint8Array(buf);
    let h: number = 0x811c9dc5;
    for (let i = 0; i < bytes.length; i++) {
      h = (h ^ bytes[i]) >>> 0;
      h = Math.imul(h, 0x01000193) >>> 0;
    }
    return `${h.toString(16)}${buf.byteLength.toString(16)}`;
  }
}

import { hilog } from '@kit.PerformanceAnalysisKit';
import { ClipItem, ClipItemRaw, ClipType } from '../model/ClipItem';
import { TypeDetector } from '../utils/TypeDetector';
import { StorageManager } from './StorageManager';
import { ImageStore } from './ImageStore';
import { Const } from '../common/Theme';
import { BubbleBridge } from '../bubble/BubbleBridge';
import { I18n } from '../common/I18n';

const TAG: string = 'CopyBubble/Store';
const DOMAIN: number = 0x1001;

export type StoreListener = () => void;

/** 统计信息 */
export class StoreStats {
  total: number = 0;
  pinned: number = 0;
  today: number = 0;
}

/**
 * 单一数据源。所有页面从这里读，写入后通过监听回调触发刷新。
 */
export class ClipStore {
  private static instance: ClipStore | null = null;
  private items: ClipItem[] = [];
  private listeners: StoreListener[] = [];
  private loaded: boolean = false;

  static getInstance(): ClipStore {
    if (ClipStore.instance === null) {
      ClipStore.instance = new ClipStore();
    }
    return ClipStore.instance;
  }

  // ---------- 订阅 ----------

  subscribe(fn: StoreListener): void {
    this.listeners.push(fn);
  }

  unsubscribe(fn: StoreListener): void {
    const idx: number = this.listeners.indexOf(fn);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  private emit(): void {
    this.listeners.forEach((fn: StoreListener) => fn());
  }

  // ---------- 读写 ----------

  async load(): Promise<void> {
    if (this.loaded) {
      return;
    }
    const sm: StorageManager = StorageManager.getInstance();
    const json: string = sm.getString(Const.KEY_ITEMS, '[]');
    try {
      const raws: ClipItemRaw[] = JSON.parse(json) as ClipItemRaw[];
      this.items = raws.map((r: ClipItemRaw) => ClipItem.fromRaw(r));
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'parse history failed, starting empty');
      this.items = [];
    }
    this.loaded = true;
    this.sort();
    this.emit();
  }

  /** 首次启动植入一条内置使用说明，归类文本并置顶；偏好位保证只播种一次 */
  async seedHelp(): Promise<void> {
    const sm: StorageManager = StorageManager.getInstance();
    if (sm.getBool(Const.KEY_HELP_SEEDED, false)) {
      return;
    }
    const item: ClipItem = new ClipItem(I18n.t('help_guide'), ClipType.TEXT, I18n.t('source_help'));
    item.pinned = true;
    this.items.unshift(item);
    this.sort();
    await this.persist();
    await sm.put(Const.KEY_HELP_SEEDED, true);
    this.emit();
  }

  private async persist(): Promise<void> {
    const raws: ClipItemRaw[] = this.items.map((i: ClipItem) => i.toRaw());
    await StorageManager.getInstance().put(Const.KEY_ITEMS, JSON.stringify(raws));
  }

  private sort(): void {
    this.items.sort((a: ClipItem, b: ClipItem): number => {
      if (a.pinned !== b.pinned) {
        return a.pinned ? -1 : 1;
      }
      return b.updateTime - a.updateTime;
    });
  }

  // ---------- 业务 ----------

  /**
   * 收录一条内容。
   * @returns 真正新增返回 ClipItem，重复或空内容返回 null
   */
  async add(content: string, source: string): Promise<ClipItem | null> {
    const text: string = content;
    if (text.trim().length === 0) {
      return null;
    }

    const dedupe: boolean = StorageManager.getInstance().getBool(Const.KEY_DEDUPE, true);
    if (dedupe) {
      const existing: ClipItem | undefined = this.items.find((i: ClipItem) => i.content === text);
      if (existing !== undefined) {
        existing.updateTime = Date.now();
        this.sort();
        await this.persist();
        this.emit();
        return null;
      }
    }

    const type: ClipType = TypeDetector.detect(text);
    const item: ClipItem = new ClipItem(text, type, source);
    this.items.unshift(item);
    this.cleanupFiles(this.trim());
    this.sort();
    await this.persist();
    this.emit();
    // 真正新增时通知气泡：触发捕获波纹并唤醒休眠中的气泡
    BubbleBridge.notifyCaptured();
    return item;
  }

  /**
   * 收录一张剪贴板图片。文件名即内容指纹，同一张图只保留一条（时间刷新）。
   * @returns 真正新增返回 ClipItem，重复或落盘失败返回 null
   */
  async addImage(imageUri: string, source: string): Promise<ClipItem | null> {
    if (imageUri.length === 0) {
      return null;
    }
    const existing: ClipItem | undefined = this.items.find((i: ClipItem) =>
      i.type === ClipType.IMAGE && i.imageUri === imageUri);
    if (existing !== undefined) {
      existing.updateTime = Date.now();
      this.sort();
      await this.persist();
      this.emit();
      return null;
    }
    const item: ClipItem = new ClipItem('', ClipType.IMAGE, source);
    item.imageUri = imageUri;
    this.items.unshift(item);
    this.cleanupFiles(this.trim());
    this.sort();
    await this.persist();
    this.emit();
    BubbleBridge.notifyCaptured();
    return item;
  }

  /** 按图片指纹找图片条目（图片识字遇到已收录同图时，补写 ocrText 用） */
  findByImage(imageUri: string): ClipItem | undefined {
    return this.items.find((i: ClipItem) => i.type === ClipType.IMAGE && i.imageUri === imageUri);
  }

  /** 缓存图片条目的 OCR 识别结果，之后搜索可直接命中图中文字 */
  async setOcrText(id: string, ocrText: string): Promise<void> {
    const item: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    if (item === undefined || item.ocrText === ocrText) {
      return;
    }
    item.ocrText = ocrText;
    await this.persist();
    this.emit();
  }

  /** 超出上限时，从未置顶的旧记录里裁掉；返回被裁掉的记录（图片文件需要联动清理）。MAX_UNLIMITED 表示无上限 */
  private trim(): ClipItem[] {
    const max: number = StorageManager.getInstance().getNumber(Const.KEY_MAX, Const.DEFAULT_MAX);
    if (max === Const.MAX_UNLIMITED || this.items.length <= max) {
      return [];
    }
    const pinned: ClipItem[] = this.items.filter((i: ClipItem) => i.pinned);
    const rest: ClipItem[] = this.items.filter((i: ClipItem) => !i.pinned);
    rest.sort((a: ClipItem, b: ClipItem): number => b.updateTime - a.updateTime);
    const keep: number = Math.max(0, max - pinned.length);
    this.items = pinned.concat(rest.slice(0, keep));
    return rest.slice(keep);
  }

  /** 记录离开列表后，删掉它独占的图片文件 */
  private cleanupFiles(dropped: ClipItem[]): void {
    dropped.forEach((i: ClipItem) => {
      if (i.imageUri.length > 0) {
        ImageStore.getInstance().remove(i.imageUri);
      }
    });
  }

  async update(id: string, content: string): Promise<void> {
    const item: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    if (item === undefined) {
      return;
    }
    item.content = content;
    item.type = TypeDetector.detect(content);
    item.updateTime = Date.now();
    this.sort();
    await this.persist();
    this.emit();
  }

  async togglePin(id: string): Promise<boolean> {
    const item: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    if (item === undefined) {
      return false;
    }
    item.pinned = !item.pinned;
    this.sort();
    await this.persist();
    this.emit();
    return item.pinned;
  }

  async markUsed(id: string): Promise<void> {
    const item: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    if (item === undefined) {
      return;
    }
    item.useCount += 1;
    await this.persist();
  }

  async remove(id: string): Promise<void> {
    const target: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    this.items = this.items.filter((i: ClipItem) => i.id !== id);
    if (target !== undefined) {
      this.cleanupFiles([target]);
    }
    await this.persist();
    this.emit();
  }

  /** 清空未置顶记录，置顶内容保留 */
  async clearUnpinned(): Promise<number> {
    const before: number = this.items.length;
    const dropped: ClipItem[] = this.items.filter((i: ClipItem) => !i.pinned);
    this.items = this.items.filter((i: ClipItem) => i.pinned);
    this.cleanupFiles(dropped);
    await this.persist();
    this.emit();
    return before - this.items.length;
  }

  async clearAll(): Promise<void> {
    this.cleanupFiles(this.items);
    this.items = [];
    await this.persist();
    this.emit();
  }

  // ---------- 查询 ----------

  getById(id: string): ClipItem | null {
    const item: ClipItem | undefined = this.items.find((i: ClipItem) => i.id === id);
    return item !== undefined ? item : null;
  }

  query(category: string, keyword: string): ClipItem[] {
    const kw: string = keyword.trim().toLowerCase();
    return this.items.filter((i: ClipItem) => {
      let hitCat: boolean = true;
      if (category === 'pinned') {
        hitCat = i.pinned;
      } else if (category !== 'all') {
        hitCat = (i.type as string) === category;
      }
      // 图片条目正文为空，靠 OCR 文字参与搜索
      const hitKw: boolean = kw.length === 0 ||
        i.content.toLowerCase().includes(kw) ||
        i.ocrText.toLowerCase().includes(kw);
      return hitCat && hitKw;
    });
  }

  /** 气泡悬浮窗只需要最近几条 */
  recent(limit: number): ClipItem[] {
    return this.items.slice(0, limit);
  }

  countOf(category: string): number {
    return this.query(category, '').length;
  }

  stats(): StoreStats {
    const s: StoreStats = new StoreStats();
    s.total = this.items.length;
    s.pinned = this.items.filter((i: ClipItem) => i.pinned).length;
    const dayStart: number = new Date(new Date().toDateString()).getTime();
    s.today = this.items.filter((i: ClipItem) => i.createTime >= dayStart).length;
    return s;
  }
}

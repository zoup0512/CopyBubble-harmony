/**
 * Copy Bubble - 数据模型
 * bundleName: com.razor.tools.copybubble
 */

import { I18n } from '../common/I18n';

/** 剪贴内容类型 */
export enum ClipType {
  TEXT = 'text',
  LINK = 'link',
  PHONE = 'phone',
  EMAIL = 'email',
  CODE = 'code',
  NUMBER = 'number',
  ADDRESS = 'address',
  IMAGE = 'image'
}

/** 持久化用的纯数据结构（可被 JSON 直接序列化） */
export interface ClipItemRaw {
  id: string;
  content: string;
  type: string;
  createTime: number;
  updateTime: number;
  pinned: boolean;
  useCount: number;
  source: string;
  /** 图片条目：clips/ 下的相对路径（旧数据没有该字段） */
  imageUri?: string;
  /** 图片条目：OCR 识别文字缓存，识别过一次后不再重复识别 */
  ocrText?: string;
}

/** 列表项模型，@Observed 以支持卡片内属性变更驱动刷新 */
@Observed
export class ClipItem {
  id: string = '';
  content: string = '';
  type: ClipType = ClipType.TEXT;
  createTime: number = 0;
  updateTime: number = 0;
  pinned: boolean = false;
  useCount: number = 0;
  source: string = '';
  imageUri: string = '';
  ocrText: string = '';

  constructor(content: string, type: ClipType, source: string) {
    const now: number = Date.now();
    this.id = `${now}_${Math.floor(Math.random() * 100000)}`;
    this.content = content;
    this.type = type;
    this.createTime = now;
    this.updateTime = now;
    this.source = source;
  }

  /** 单行预览：折叠换行与连续空白 */
  get preview(): string {
    return this.content.replace(/\s+/g, ' ').trim();
  }

  /** 图片条目的单行预览：优先 OCR 文字 */
  get imagePreview(): string {
    return this.ocrText.replace(/\s+/g, ' ').trim();
  }

  get charCount(): number {
    return this.content.length;
  }

  toRaw(): ClipItemRaw {
    const raw: ClipItemRaw = {
      id: this.id,
      content: this.content,
      type: this.type as string,
      createTime: this.createTime,
      updateTime: this.updateTime,
      pinned: this.pinned,
      useCount: this.useCount,
      source: this.source
    };
    if (this.imageUri.length > 0) {
      raw.imageUri = this.imageUri;
    }
    if (this.ocrText.length > 0) {
      raw.ocrText = this.ocrText;
    }
    return raw;
  }

  static fromRaw(raw: ClipItemRaw): ClipItem {
    const item: ClipItem = new ClipItem(raw.content, raw.type as ClipType, raw.source);
    item.id = raw.id;
    item.createTime = raw.createTime;
    item.updateTime = raw.updateTime;
    item.pinned = raw.pinned;
    item.useCount = raw.useCount;
    item.imageUri = raw.imageUri !== undefined ? raw.imageUri : '';
    item.ocrText = raw.ocrText !== undefined ? raw.ocrText : '';
    return item;
  }
}

/** 分类筛选项 */
export class Category {
  key: string = 'all';
  label: string = '';

  constructor(key: string, label: string) {
    this.key = key;
    this.label = label;
  }
}

/** 取分类列表，label 按当前语言解析。需在 I18n.init() 之后调。 */
export function getCategories(): Category[] {
  return [
    new Category('all', I18n.t('cat_all')),
    new Category('pinned', I18n.t('cat_pinned')),
    new Category(ClipType.LINK as string, I18n.t('type_link')),
    new Category(ClipType.CODE as string, I18n.t('type_code')),
    new Category(ClipType.PHONE as string, I18n.t('type_phone')),
    new Category(ClipType.EMAIL as string, I18n.t('type_email')),
    new Category(ClipType.TEXT as string, I18n.t('type_text')),
    new Category(ClipType.IMAGE as string, I18n.t('type_image'))
  ];
}

/** 路由参数：ArkTS 的 navDestination 只接受 object，不能直接塞字符串 */
export class NavParam {
  id: string = '';

  constructor(id: string) {
    this.id = id;
  }
}

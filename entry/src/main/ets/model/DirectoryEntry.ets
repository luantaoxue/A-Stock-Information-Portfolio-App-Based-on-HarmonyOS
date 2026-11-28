/**
 * @file DirectoryEntry.ets
 * @description 全A股目录条目模型。StockDirectoryService 从服务器 /stocks
 * 接口拉取约 5900+ 只股票清单并缓存到本地，每条记录即一个 DirectoryEntry，
 * 供选股页（StockPickPage / AlertStockPickPage）搜索与展示。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 股票目录条目：全A股清单（约 5900+ 只）的单条记录。
 *
 * 仅包含代码与名称两个字段，保证大规模清单在序列化（文件缓存）、
 * 传输与搜索时保持轻量。
 *
 * @example
 * ```ts
 * const e = new DirectoryEntry();
 * e.code = '600519.SH';
 * e.name = '贵州茅台';
 * ```
 */
export class DirectoryEntry {
  code: string = '';  // 完整代码，如 600519.SH / 000001.SZ / 430047.BJ
  name: string = '';  // 证券名称，如 贵州茅台
}

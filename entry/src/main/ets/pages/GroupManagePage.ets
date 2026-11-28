/**
 * @file GroupManagePage.ets
 * @description 分组管理页（@Entry）。新建分组（输入名称 + 创建）、
 * 重命名（行内编辑）、删除分组（二次确认）；组间平均涨跌以横向
 * 比例条对比展示（红涨绿跌、按最大绝对值归一化），点击卡片进入
 * 分组详情。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { GroupStats, GroupStatsResult, StockGroup } from '../model/StockGroup';
import { GroupService } from '../service/GroupService';
import { QuoteService } from '../service/QuoteService';
import { FormatUtil } from '../utils/FormatUtil';
import { GroupDetailPageParams } from './GroupDetailPage';

/**
 * 分组管理页：新建/删除分组 + 组间平均涨跌对比。
 * 订阅 GroupService 变更通知，分组增删改后列表自动刷新；
 * 统计数据取自 QuoteService 当前快照。
 */
@Entry
@Component
struct GroupManagePage {
  /** 全部分组 */
  @State groups: StockGroup[] = [];
  /** 各分组统计（与 groups 顺序一致） */
  @State stats: GroupStatsResult[] = [];
  /** 新建分组输入文本 */
  @State newGroupName: string = '';
  /** 正在重命名的分组 ID（空串为非重命名态） */
  @State renamingId: string = '';
  /** 重命名输入文本 */
  @State renameText: string = '';
  /** 分组变更回调 */
  private groupListener = (): void => {
    this.refresh();
  };

  /**
   * 页面挂载：加载分组与统计并订阅分组变更。
   */
  aboutToAppear(): void {
    this.refresh();
    GroupService.getInstance().subscribe(this.groupListener);
  }

  /**
   * 页面卸载：取消订阅。
   */
  aboutToDisappear(): void {
    GroupService.getInstance().unsubscribe(this.groupListener);
  }

  /**
   * 刷新分组列表与各组统计（数量/平均涨跌等，供对比条展示）。
   */
  private refresh(): void {
    const groups = GroupService.getInstance().getGroups();
    this.groups = groups;
    // 逐组汇总成员行情并计算统计
    const qs = QuoteService.getInstance();
    const stats: GroupStatsResult[] = [];
    for (let i = 0; i < groups.length; i++) {
      const quotes: StockQuote[] = [];
      const codes = groups[i].stockCodes;
      for (let j = 0; j < codes.length; j++) {
        const q = qs.getQuote(codes[j]);
        if (q !== null) {
          quotes.push(q);
        }
      }
      stats.push(GroupStats.compute(quotes));
    }
    this.stats = stats;
  }

  /**
   * 创建分组：名称为空（或创建失败）弹提示，成功后清空输入框。
   */
  private createGroup(): void {
    const g = GroupService.getInstance().createGroup(this.newGroupName);
    if (g === null) {
      this.getUIContext().showAlertDialog({ message: '请输入分组名称' });
      return;
    }
    this.newGroupName = '';
  }

  /**
   * 删除分组（二次确认弹窗，防止误删）。
   *
   * @param groupId 分组 ID
   * @param name    分组名称（弹窗展示）
   */
  private confirmDelete(groupId: string, name: string): void {
    this.getUIContext().showAlertDialog({
      message: '确认删除分组「' + name + '」？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          GroupService.getInstance().deleteGroup(groupId);
        }
      }
    });
  }

  /**
   * 进入行内重命名态：记录目标分组 ID 并预填当前名称。
   *
   * @param g 目标分组
   */
  private startRename(g: StockGroup): void {
    this.renamingId = g.id;
    this.renameText = g.name;
  }

  /**
   * 取消重命名（退出行内编辑态）。
   */
  private cancelRename(): void {
    this.renamingId = '';
  }

  /**
   * 确认重命名：名称非法（空）弹提示，无论成败退出编辑态。
   */
  private confirmRename(): void {
    const ok = GroupService.getInstance().renameGroup(this.renamingId, this.renameText);
    if (!ok) {
      this.getUIContext().showAlertDialog({ message: '请输入分组名称' });
    }
    this.renamingId = '';
  }

  /**
   * 返回上一页。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 跳转分组详情页。
   *
   * @param groupId 分组 ID
   */
  private goDetail(groupId: string): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/GroupDetailPage',
      params: new GroupDetailPageParams(groupId)
    }).catch(() => {
    });
  }

  /**
   * 全部分组平均涨跌幅的最大绝对值（对比条归一化基准，
   * 最小 0.01 防除零）。
   *
   * @returns 最大绝对平均涨跌幅
   */
  private maxAbsAvg(): number {
    let max = 0.01; // 最小基准，防止全 0 时除零
    for (let i = 0; i < this.stats.length; i++) {
      const abs = Math.abs(this.stats[i].avgChangePercent);
      if (abs > max) {
        max = abs;
      }
    }
    return max;
  }

  /**
   * 对比条宽度百分比：按最大绝对值归一化，夹取 [4, 100]
   * （最小 4% 保证空分组也可见）。
   *
   * @param idx 分组下标
   * @returns 宽度百分比（4~100）
   */
  private barPercent(idx: number): number {
    if (idx >= this.stats.length) {
      return 0;
    }
    const pct = Math.abs(this.stats[idx].avgChangePercent) / this.maxAbsAvg() * 100;
    return Math.max(4, Math.min(100, pct));
  }

  /**
   * 对比条颜色：平均涨跌 >=0 红、<0 绿、越界灰。
   *
   * @param idx 分组下标
   * @returns 十六进制颜色字符串
   */
  private barColor(idx: number): string {
    if (idx >= this.stats.length) {
      return '#CCCCCC';
    }
    return this.stats[idx].avgChangePercent >= 0 ? '#E64340' : '#0A9C56';
  }

  /**
   * 分组平均涨跌文本（带符号百分比，越界 '--'）。
   *
   * @param idx 分组下标
   * @returns 如 '+1.25%'
   */
  private avgText(idx: number): string {
    if (idx >= this.stats.length) {
      return '--';
    }
    return FormatUtil.signedPercent(this.stats[idx].avgChangePercent);
  }

  /**
   * 分组成员数量文本（越界 '0只'）。
   *
   * @param idx 分组下标
   * @returns 如 '5只'
   */
  private memberText(idx: number): string {
    if (idx >= this.stats.length) {
      return '0只';
    }
    return this.stats[idx].count + '只';
  }

  /**
   * 分组卡片键后缀（统计值与重命名态变化时强制 ForEach 刷新）。
   *
   * @param idx 分组下标
   * @returns 键后缀片段
   */
  private keySuffix(idx: number): string {
    if (idx >= this.stats.length) {
      return 'none';
    }
    const s = this.stats[idx];
    return s.count + ',' + s.avgChangePercent.toFixed(2);
  }

  /**
   * 页面骨架：返回栏 → 新建分组输入行 → 分组对比卡片列表（空态提示）。
   */
  build() {
    Column() {
      // 顶部返回栏
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Text('分组管理')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      // 新建分组：名称输入 + 创建按钮
      Row({ space: 10 }) {
        TextInput({ placeholder: '输入新分组名称', text: this.newGroupName })
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .backgroundColor(Color.White)
          .onChange((value: string) => {
            this.newGroupName = value;
          })
        Button('创建')
          .width(76)
          .height(40)
          .fontSize(14)
          .backgroundColor('#2A5CAA')
          .onClick(() => {
            this.createGroup();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })

      if (this.groups.length === 0) {
        // 空态：引导创建分组
        Column() {
          Text('暂无分组，先创建一个吧')
            .fontSize(14)
            .fontColor('#999999')
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        // 分组对比卡片：标题行（名称/数量/重命名/删除 或 行内重命名输入）
        // + 平均涨跌对比条 + 统计与详情入口
        List({ space: 10 }) {
          ForEach(this.groups, (g: StockGroup, idx: number) => {
            ListItem() {
              Column() {
                if (this.renamingId === g.id) {
                  // 行内重命名态：输入框 + 确定/取消
                  Row({ space: 8 }) {
                    TextInput({ placeholder: '输入新分组名称', text: this.renameText })
                      .layoutWeight(1)
                      .height(36)
                      .fontSize(14)
                      .backgroundColor('#F5F6F8')
                      .onChange((value: string) => {
                        this.renameText = value;
                      })
                    Text('确定')
                      .fontSize(13)
                      .fontColor(Color.White)
                      .backgroundColor('#2A5CAA')
                      .borderRadius(4)
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .onClick(() => {
                        this.confirmRename();
                      })
                    Text('取消')
                      .fontSize(13)
                      .fontColor('#666666')
                      .padding({ left: 4, right: 4, top: 7, bottom: 7 })
                      .onClick(() => {
                        this.cancelRename();
                      })
                  }
                  .width('100%')
                } else {
                  // 常规态：名称 + 成员数 + 重命名/删除操作
                  Row() {
                    Text(g.name)
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#222222')
                    Blank()
                    Text(this.memberText(idx))
                      .fontSize(12)
                      .fontColor('#999999')
                      .margin({ right: 12 })
                    Text('重命名')
                      .fontSize(12)
                      .fontColor('#2A5CAA')
                      .padding({ left: 4, right: 4, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.startRename(g);
                      })
                    Text('删除')
                      .fontSize(12)
                      .fontColor('#E64340')
                      .margin({ left: 8 })
                      .padding({ left: 4, right: 4, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.confirmDelete(g.id, g.name);
                      })
                  }
                  .width('100%')
                }

                // 组间平均涨跌对比条（归一化宽度、方向着色）
                Row() {
                  Row()
                    .width(this.barPercent(idx) + '%')
                    .height(8)
                    .backgroundColor(this.barColor(idx))
                    .borderRadius(4)
                }
                .width('100%')
                .height(8)
                .backgroundColor('#F0F0F0')
                .borderRadius(4)
                .margin({ top: 12 })

                // 统计文本 + 详情入口（整卡点击亦可进入详情）
                Row() {
                  Text('平均涨跌 ' + this.avgText(idx))
                    .fontSize(12)
                    .fontColor('#666666')
                  Blank()
                  Text('查看详情 >')
                    .fontSize(12)
                    .fontColor('#2A5CAA')
                }
                .width('100%')
                .margin({ top: 10 })
              }
              .width('100%')
              .padding(14)
              .borderRadius(10)
              .backgroundColor(Color.White)
              .onClick(() => {
                this.goDetail(g.id);
              })
            }
          }, (g: StockGroup, idx: number) => idx + '|' + g.id + '|' + g.name + '|' + this.keySuffix(idx)
            + (this.renamingId === g.id ? '|renaming' : ''))
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 16, right: 16, top: 12 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}

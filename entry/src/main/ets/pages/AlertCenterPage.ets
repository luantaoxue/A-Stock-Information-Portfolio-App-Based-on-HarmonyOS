/**
 * @file AlertCenterPage.ets
 * @description 提醒中心页（@Entry）。集中管理价格提醒：规则列表
 * （启停开关/编辑/删除，删除需二次确认）、触发历史（清空）、
 * 测试提醒音入口与新建规则入口。规则或历史变化时经 AlertEngine
 * 订阅实时刷新。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { AlertCondition, AlertHistoryItem, AlertRule, ConditionType, LogicType } from '../model/AlertRule';
import { AlertEngine } from '../service/AlertEngine';
import { NotificationService } from '../service/NotificationService';
import { StockDirectoryService } from '../service/StockDirectoryService';
import { DateUtil } from '../utils/DateUtil';
import { AlertRuleEditParams } from './AlertRuleEditPage';

/**
 * 提醒中心：规则启停/编辑/删除 + 触发历史 + 测试提醒音。
 * 订阅 AlertEngine 变更通知，规则评估触发后列表自动更新。
 */
@Entry
@Component
struct AlertCenterPage {
  /** 提醒规则列表 */
  @State rules: AlertRule[] = [];
  /** 触发历史（最新在前） */
  @State history: AlertHistoryItem[] = [];
  /** 规则/历史变更回调 */
  private alertListener = (): void => {
    this.refresh();
  };

  /**
   * 页面挂载：加载规则与历史并订阅 AlertEngine 变更。
   */
  aboutToAppear(): void {
    this.refresh();
    AlertEngine.getInstance().subscribe(this.alertListener);
  }

  /**
   * 页面卸载：取消订阅，防止内存泄漏。
   */
  aboutToDisappear(): void {
    AlertEngine.getInstance().unsubscribe(this.alertListener);
  }

  /**
   * 刷新规则列表与触发历史。
   */
  private refresh(): void {
    this.rules = AlertEngine.getInstance().getRules();
    this.history = AlertEngine.getInstance().getHistory();
  }

  /**
   * 切换规则启停状态（Toggle 开关点击）。
   *
   * @param rule 目标规则
   */
  private toggleRule(rule: AlertRule): void {
    AlertEngine.getInstance().setRuleEnabled(rule.id, !rule.enabled);
  }

  /**
   * 跳转规则编辑页（编辑已有规则）。
   *
   * @param ruleId 规则 ID
   */
  private editRule(ruleId: string): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AlertRuleEditPage',
      params: new AlertRuleEditParams(ruleId, '')
    }).catch(() => {
    });
  }

  /**
   * 删除规则（二次确认弹窗，防止误删）。
   *
   * @param rule 目标规则
   */
  private confirmDelete(rule: AlertRule): void {
    this.getUIContext().showAlertDialog({
      message: '确认删除规则「' + rule.name + '」？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          AlertEngine.getInstance().deleteRule(rule.id);
        }
      }
    });
  }

  /**
   * 跳转规则编辑页（新建空规则）。
   */
  private goNewRule(): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AlertRuleEditPage',
      params: new AlertRuleEditParams('', '')
    }).catch(() => {
    });
  }

  /**
   * 测试提醒音（铃声 + 震动，与真实提醒一致）。
   */
  private testRingtone(): void {
    NotificationService.testRingtone();
  }

  /**
   * 清空触发历史。
   */
  private clearHistory(): void {
    AlertEngine.getInstance().clearHistory();
  }

  /**
   * 返回上一页。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 单个条件的展示文本：优先股票目录名（未知代码回退代码本身），
   * 按条件类型输出"涨跌幅 x%~y%"或"价格 x元~y元"。
   *
   * @param cond 提醒条件
   * @returns 条件描述文本
   */
  private conditionText(cond: AlertCondition): string {
    const name = StockDirectoryService.getInstance().nameOf(cond.stockCode);
    const display = name.length > 0 ? name : cond.stockCode;
    if (cond.conditionType === ConditionType.PERCENT) {
      return display + '涨跌幅 ' + cond.minValue + '%~' + cond.maxValue + '%';
    }
    return display + '价格 ' + cond.minValue + '元~' + cond.maxValue + '元';
  }

  /**
   * 规则全部条件的拼接文本：按逻辑类型以" 或 "/" 且 "连接。
   *
   * @param rule 提醒规则
   * @returns 条件列表描述文本
   */
  private conditionsText(rule: AlertRule): string {
    const joiner = rule.logicType === LogicType.ANY ? ' 或 ' : ' 且 ';
    const parts: string[] = [];
    for (let i = 0; i < rule.conditions.length; i++) {
      parts.push(this.conditionText(rule.conditions[i]));
    }
    return parts.join(joiner);
  }

  /**
   * 规则逻辑类型文本（任一满足 / 全部满足）。
   *
   * @param rule 提醒规则
   * @returns 逻辑描述文本
   */
  private logicText(rule: AlertRule): string {
    return rule.logicType === LogicType.ANY ? '任一满足' : '全部满足';
  }

  /**
   * 规则卡片键后缀（启停/条件数/触发时间变化时强制 ForEach 刷新）。
   *
   * @param rule 提醒规则
   * @returns 键后缀片段
   */
  private ruleKeySuffix(rule: AlertRule): string {
    return (rule.enabled ? '1' : '0') + '|' + rule.conditions.length + '|' + rule.lastFireTime;
  }

  /**
   * 页面骨架：返回栏 → 提示行（含测试提醒音）→ 规则列表 → 触发历史。
   */
  build() {
    Column() {
      // 顶部返回栏：返回键 + 标题 + 新建入口
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Text('提醒中心')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
        Text('新建')
          .fontSize(14)
          .fontColor('#2A5CAA')
          .padding({ left: 12, right: 4, top: 6, bottom: 6 })
          .onClick(() => {
            this.goNewRule();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      Scroll() {
        Column() {
          // 提示行：触发说明 + 测试提醒音入口
          Row() {
            Text('提醒触发时会发送通知并响铃')
              .fontSize(11)
              .fontColor('#999999')
              .layoutWeight(1)
            Text('测试提醒音')
              .fontSize(12)
              .fontColor('#2A5CAA')
              .onClick(() => {
                this.testRingtone();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10 })

          // 规则区标题（含数量统计）
          Row() {
            Text('提醒规则')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#222222')
            Blank()
            Text(this.rules.length + '条')
              .fontSize(12)
              .fontColor('#999999')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 6 })

          if (this.rules.length === 0) {
            // 空态：引导新建
            Column() {
              Text('暂无提醒规则')
                .fontSize(13)
                .fontColor('#999999')
              Text('点击右上角"新建"创建')
                .fontSize(11)
                .fontColor('#BBBBBB')
                .margin({ top: 4 })
            }
            .width('100%')
            .padding(20)
            .borderRadius(10)
            .backgroundColor(Color.White)
          } else {
            // 规则卡片：名称+启停开关 / 条件描述 / 逻辑+编辑+删除
            ForEach(this.rules, (rule: AlertRule, idx: number) => {
              Column() {
                Row() {
                  Text(rule.name)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#222222')
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
                    .onClick(() => {
                      this.toggleRule(rule);
                    })
                }
                .width('100%')

                Text(this.conditionsText(rule))
                  .fontSize(12)
                  .fontColor('#666666')
                  .margin({ top: 6 })
                  .width('100%')

                Row() {
                  Text(this.logicText(rule))
                    .fontSize(11)
                    .fontColor('#999999')
                  Blank()
                  Text('编辑')
                    .fontSize(12)
                    .fontColor('#2A5CAA')
                    .margin({ left: 16 })
                    .onClick(() => {
                      this.editRule(rule.id);
                    })
                  Text('删除')
                    .fontSize(12)
                    .fontColor('#E64340')
                    .margin({ left: 16 })
                    .onClick(() => {
                      this.confirmDelete(rule);
                    })
                }
                .width('100%')
                .margin({ top: 8 })
              }
              .width('100%')
              .padding(14)
              .borderRadius(10)
              .backgroundColor(Color.White)
              .margin({ bottom: 10 })
            }, (rule: AlertRule, idx: number) => idx + '|' + rule.id + '|' + rule.name + '|' + this.ruleKeySuffix(rule))
          }

          // 历史区标题（含清空入口）
          Row() {
            Text('触发历史')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#222222')
            Blank()
            Text('清空')
              .fontSize(12)
              .fontColor('#999999')
              .onClick(() => {
                this.clearHistory();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 6 })

          if (this.history.length === 0) {
            // 空态
            Column() {
              Text('暂无触发记录')
                .fontSize(13)
                .fontColor('#999999')
            }
            .width('100%')
            .padding(20)
            .borderRadius(10)
            .backgroundColor(Color.White)
          } else {
            // 历史卡片：规则名 + 触发时间 / 触发消息
            ForEach(this.history, (h: AlertHistoryItem, idx: number) => {
              Column() {
                Row() {
                  Text(h.ruleName)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#333333')
                    .layoutWeight(1)
                  Text(DateUtil.formatDateTime(h.fireTime))
                    .fontSize(11)
                    .fontColor('#AAAAAA')
                }
                .width('100%')

                Text(h.message)
                  .fontSize(12)
                  .fontColor('#666666')
                  .margin({ top: 4 })
                  .width('100%')
              }
              .width('100%')
              .padding(12)
              .borderRadius(8)
              .backgroundColor(Color.White)
              .margin({ bottom: 8 })
            }, (h: AlertHistoryItem, idx: number) => idx + '|' + h.ruleId + '|' + h.fireTime)
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}

/**
 * 快门速度标称表（BUG2）：相机上报的是真实曝光时长（EXPOSURE_TIME 属性 0.1ms 单位，
 * 经调用方 ×0.1 转 ms），与机内标称档位存在机械误差（如 1/3200 档上报 0.30ms，
 * 旧公式直除得 1/3333）。本表按尼康 1/3 档完整阶梯（30s…1/8000）吸附：
 * |log2(实测/标称)| ≤ 0.25EV 视为命中该档；吸附失败回退实测直算（分数四舍五入/秒一位小数）。
 */

/** 单个标称快门档位（ms=标称曝光时长，label=显示文本） */
class ShutterStep {
  readonly ms: number;
  readonly label: string;

  constructor(ms: number, label: string) {
    this.ms = ms;
    this.label = label;
  }
}

/** 秒档标称值（30s…1s，尼康 1/3 档阶梯） */
const SEC_STEPS: Array<number> = [30, 25, 20, 15, 13, 10, 8, 6, 5, 4, 3.2, 2.5, 2, 1.6, 1.3, 1];

/** 分数档分母（1/1.3…1/8000，尼康 1/3 档阶梯） */
const FRAC_DENOMS: Array<number> = [1.3, 1.6, 2, 2.5, 3.2, 4, 5, 6, 8, 10, 13, 15, 20, 25, 32, 40, 50,
  64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000,
  5000, 6400, 8000];

/** 吸附阈值（EV）：|log2(实测/标称)| 不超过该值视为命中标称档 */
const SNAP_EV: number = 0.25;

/** 快门速度格式化（标称吸附）：输入曝光时长 ms，输出如「1/3200」「2.5s」 */
export class ShutterTable {
  private static steps: Array<ShutterStep> | undefined = undefined;

  static format(ms: number): string {
    if (ms <= 0) {
      return '--';
    }
    const steps: Array<ShutterStep> = ShutterTable.getSteps();
    let best: ShutterStep | undefined = undefined;
    let bestEv: number = Number.MAX_VALUE;
    for (const step of steps) {
      const ev: number = Math.abs(Math.log2(ms / step.ms));
      if (ev < bestEv) {
        bestEv = ev;
        best = step;
      }
    }
    if (best !== undefined && bestEv <= SNAP_EV) {
      return best.label;
    }
    // 回退：无标称档命中，按实测直算（<1s 分数四舍五入，≥1s 一位小数秒）
    if (ms < 1000) {
      return '1/' + Math.round(1000 / ms);
    }
    return Math.round(ms / 100) / 10 + 's';
  }

  private static getSteps(): Array<ShutterStep> {
    if (ShutterTable.steps !== undefined) {
      return ShutterTable.steps;
    }
    const list: Array<ShutterStep> = [];
    for (const sec of SEC_STEPS) {
      list.push(new ShutterStep(sec * 1000, ShutterTable.secLabel(sec)));
    }
    for (const denom of FRAC_DENOMS) {
      list.push(new ShutterStep(1000 / denom, ShutterTable.fracLabel(denom)));
    }
    ShutterTable.steps = list;
    return list;
  }

  private static secLabel(sec: number): string {
    return Math.round(sec * 10) / 10 + 's';
  }

  private static fracLabel(denom: number): string {
    return '1/' + denom;
  }
}

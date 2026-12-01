import { ConnState, PreviewQuality } from '../model/CameraTypes';
import { LiveViewFps } from '../core/camera/LiveViewEngine';

/** 连接状态文案（向导页状态行 / 设置页状态卡共用） */
export function connStateLabel(state: ConnState): string {
  switch (state) {
    case ConnState.Idle:
      return '未连接';
    case ConnState.WaitingWifi:
      return '未找到相机';
    case ConnState.Probing:
      return '探测相机中…';
    case ConnState.Handshaking:
      return '正在建立连接…';
    case ConnState.Ready:
      return '已连接';
    case ConnState.LiveViewActive:
      return '实时取景中';
    case ConnState.Reconnecting:
      return '正在重连…';
    case ConnState.Error:
      return '连接异常';
    default:
      return '';
  }
}

/** 连接状态指示色（状态圆点共用） */
export function stateColor(state: ConnState): ResourceColor {
  if (state === ConnState.Ready || state === ConnState.LiveViewActive) {
    return '#2E7D32';
  }
  if (state === ConnState.Error) {
    return '#C62828';
  }
  return '#666666';
}

/** 取景帧率档位展示名（设置页菜单行 / 帧率子页共用） */
export function fpsLabel(fps: number): string {
  switch (fps) {
    case LiveViewFps.LOW:
      return '省电 10fps';
    case LiveViewFps.HIGH:
      return '流畅 24fps';
    case LiveViewFps.MID:
      return '标准 15fps';
    default:
      return '标准 15fps';
  }
}

/** 大图预览质量档位展示名（设置页菜单行 / 预览质量子页共用） */
export function previewQualityLabel(q: number): string {
  switch (q) {
    case PreviewQuality.LOW:
      return '低';
    case PreviewQuality.HIGH:
      return '高';
    case PreviewQuality.ORIGINAL:
      return '原图';
    case PreviewQuality.MEDIUM:
      return '中';
    default:
      return '中';
  }
}

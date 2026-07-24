import { RecordingFile } from '../model/RecordingFile';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';

export function showToast(message: string): void {
  try {
    promptAction.openToast({ message });
  } catch (e) {
    console.error(`showToast failed: ${(e as Error).message}`);
  }
}

export interface ResolutionOption {
  key: string;
  labelKey: string;
  width: number;
  height: number;
  baseBitrate: number;
}

export interface QualityOption {
  key: string;
  labelKey: string;
  multiplier: number;
}

export const RESOLUTION_OPTIONS: ResolutionOption[] = [
  { key: '480p', labelKey: 'ipcam_resolution_480p', width: 640, height: 480, baseBitrate: 1_200_000 },
  { key: '720p', labelKey: 'ipcam_resolution_720p', width: 1280, height: 720, baseBitrate: 2_500_000 },
  { key: '1080p', labelKey: 'ipcam_resolution_1080p', width: 1920, height: 1080, baseBitrate: 4_500_000 },
];

export const QUALITY_OPTIONS: QualityOption[] = [
  { key: 'low', labelKey: 'ipcam_quality_low', multiplier: 0.6 },
  { key: 'balanced', labelKey: 'ipcam_quality_balanced', multiplier: 1.0 },
  { key: 'high', labelKey: 'ipcam_quality_high', multiplier: 1.6 },
];

export const FPS_OPTIONS: number[] = [15, 24, 30];

export interface ThemeOptionItem {
  value: string;
  label: string;
}

export interface SnapshotGroup {
  label: string;
  items: RecordingFile[];
}

export function formatDateGroupLabel(timestamp: number, context: common.Context): string {
  const date = new Date(timestamp);
  const now = new Date();
  const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const yesterdayStart = new Date(todayStart.getTime() - 86400000);
  const dateStart = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  if (dateStart.getTime() === todayStart.getTime()) return context.resourceManager.getStringByNameSync('date_today');
  if (dateStart.getTime() === yesterdayStart.getTime()) return context.resourceManager.getStringByNameSync('date_yesterday');
  return context.resourceManager.getStringByNameSync('date_format_long').replace('%d', String(date.getFullYear())).replace('%d', String(date.getMonth() + 1)).replace('%d', String(date.getDate()));
}

export function groupSnapshotsByDate(snapshots: RecordingFile[], context: common.Context): SnapshotGroup[] {
  const groups: SnapshotGroup[] = [];
  for (const s of snapshots) {
    const ts = s.startTime ?? 0;
    const label = ts > 0 ? formatDateGroupLabel(ts, context) : context.resourceManager.getStringByNameSync('date_unknown');
    let group = groups.find(g => g.label === label);
    if (!group) {
      group = { label, items: [] };
      groups.push(group);
    }
    group.items.push(s);
  }
  return groups;
}

export class FormatUtils {
  static size(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < 1024 * 1024 * 1024) {
      return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
    }
    return `${(bytes / 1024 / 1024 / 1024).toFixed(1)} GB`;
  }

  static time(milliseconds: number): string {
    if (milliseconds <= 0) {
      return '';
    }
    const date = new Date(milliseconds);
    const month = (date.getMonth() + 1).toString().padStart(2, '0');
    const day = date.getDate().toString().padStart(2, '0');
    const hour = date.getHours().toString().padStart(2, '0');
    const minute = date.getMinutes().toString().padStart(2, '0');
    return `${date.getFullYear()}-${month}-${day} ${hour}:${minute}`;
  }

  static icon(name: string, isDirectory: boolean): string {
    if (isDirectory) {
      return '📁';
    }
    const lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.png') ||
      lower.endsWith('.webp') || lower.endsWith('.gif')) {
      return '🖼️';
    }
    if (lower.endsWith('.mp3') || lower.endsWith('.wav') || lower.endsWith('.flac')) {
      return '🎵';
    }
    if (lower.endsWith('.mp4') || lower.endsWith('.mkv') || lower.endsWith('.mov')) {
      return '🎬';
    }
    if (lower.endsWith('.zip') || lower.endsWith('.7z') || lower.endsWith('.tar') ||
      lower.endsWith('.gz')) {
      return '🗜️';
    }
    if (lower.endsWith('.pdf')) {
      return '📕';
    }
    if (lower.endsWith('.txt') || lower.endsWith('.md') || lower.endsWith('.json')) {
      return '📄';
    }
    return '📦';
  }
}

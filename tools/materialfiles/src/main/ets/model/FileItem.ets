export enum SortMode {
  NAME_ASC = 0,
  NAME_DESC = 1,
  TIME_DESC = 2,
  SIZE_DESC = 3
}

export class FileItem {
  name: string = '';
  path: string = '';
  isDirectory: boolean = false;
  size: number = 0;
  modifiedTime: number = 0;

  constructor(name: string, path: string, isDirectory: boolean, size: number, modifiedTime: number) {
    this.name = name;
    this.path = path;
    this.isDirectory = isDirectory;
    this.size = size;
    this.modifiedTime = modifiedTime;
  }
}

export class ClipboardItem {
  sourcePath: string = '';
  cut: boolean = false;

  constructor(sourcePath: string, cut: boolean) {
    this.sourcePath = sourcePath;
    this.cut = cut;
  }
}

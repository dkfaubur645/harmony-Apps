import { common } from '@kit.AbilityKit';

/**
 * Minimal structural interfaces so I18n helpers can accept any @Component instance
 * (which exposes getUIContext()) without depending on the ArkUI component base type.
 */
interface ContextProvider {
  getUIContext(): Object;
}

interface HostContextHolder {
  getHostContext(): common.Context | undefined;
}

function contextOf(provider: ContextProvider): common.Context {
  const uiContext = provider.getUIContext() as HostContextHolder;
  return uiContext.getHostContext() as common.Context;
}

export function rstr(context: common.Context, name: string, ...params: string[]): string {
  try {
    let value: string = context.resourceManager.getStringByNameSync(name);
    if (params.length > 0) {
      for (const p of params) {
        value = value.replace('%s', p);
      }
    }
    return value;
  } catch (e) {
    console.error(`rstr failed for '${name}': ${(e as Error).message}`);
    return name;
  }
}

export function rstrNum(context: common.Context, name: string, ...params: number[]): string {
  try {
    let value: string = context.resourceManager.getStringByNameSync(name);
    if (params.length > 0) {
      for (const p of params) {
        value = value.replace('%d', String(p));
      }
    }
    return value;
  } catch (e) {
    console.error(`rstrNum failed for '${name}': ${(e as Error).message}`);
    return name;
  }
}

/**
 * Convenience wrappers that take a @Component instance (anything exposing getUIContext())
 * so callers avoid the deprecated global getContext() AND the throwing getStringByNameSync()
 * in one call, clearing both ArkTS warnings at once.
 */
export function rstrOf(provider: ContextProvider, name: string, ...params: string[]): string {
  return rstr(contextOf(provider), name, ...params);
}

export function rstrNumOf(provider: ContextProvider, name: string, ...params: number[]): string {
  return rstrNum(contextOf(provider), name, ...params);
}

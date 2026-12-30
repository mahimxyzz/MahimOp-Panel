import fs from 'node:fs';
import path from 'node:path';

export type AppRuntime = 'python' | 'nodejs';

export const isAppRuntime = (s: unknown): s is AppRuntime => s === 'python' || s === 'nodejs';

const STARTER: Record<AppRuntime, { file: string; code: string }> = {
    python: { file: 'main.py', code: 'print("Hello from Python! Edit main.py in the File Manager.")\n' },
    nodejs: { file: 'index.js', code: 'console.log("Hello from Node.js! Edit index.js in the File Manager.");\n' },
};

/** The user's main file, which must stay inside the server folder. */
export function mainFile(runtime: AppRuntime, serverDir: string, value?: string): string {
    const file = (value || '').trim() || STARTER[runtime].file;
    const rel = path.relative(serverDir, path.resolve(serverDir, file));
    if (file.startsWith('-') || !rel || rel.startsWith('..') || path.isAbsolute(rel)) {
        throw new Error(`Invalid main file "${file}"`);
    }
    return rel;
}

export function writeStarter(runtime: AppRuntime, serverDir: string, value?: string): void {
    fs.mkdirSync(serverDir, { recursive: true });
    const target = path.join(serverDir, mainFile(runtime, serverDir, value));
    if (fs.existsSync(target)) return;
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, STARTER[runtime].code);
}

/** Commands run in order; the last one is the server itself. No shell is involved. */
export function appCommands(
    runtime: AppRuntime,
    serverDir: string,
    file: string,
    memoryMb: number
): Array<[string, string[]]> {
    const has = (name: string) => fs.existsSync(path.join(serverDir, name));
    const steps: Array<[string, string[]]> = [];
    if (runtime === 'python') {
        const python = path.join(serverDir, '.venv', 'bin', 'python');
        if (!has('.venv/bin/pip')) steps.push(['python3', ['-m', 'venv', '.venv']]);
        if (has('requirements.txt')) steps.push([python, ['-m', 'pip', 'install', '-r', 'requirements.txt']]);
        steps.push([python, ['-u', file]]);
    } else {
        if (has('package.json')) steps.push(['npm', ['install', '--omit=dev', '--no-audit', '--no-fund']]);
        const heap = memoryMb > 0 ? [`--max-old-space-size=${Math.max(64, Math.floor(memoryMb * 0.75))}`] : [];
        steps.push([process.execPath, [...heap, file]]);
    }
    return steps;
}

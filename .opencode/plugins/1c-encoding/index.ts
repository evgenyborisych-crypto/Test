import { Plugin } from "@opencode/plugin"
import { appendFile, mkdir, readFile, writeFile } from "node:fs/promises"
import { dirname, extname, isAbsolute, join, resolve } from "node:path"

/**
 * Принудительная нормализация файлов выгрузки 1С.
 *
 * Навык 1c-files объясняет правило, но совет можно забыть. Плагин закрывает это
 * принудительно: сразу после записи файла инструментом write/edit приводит его
 * к тому виду, который ожидает платформа.
 *
 * Правила (проверены на выгрузке БИТ.ВУЗ):
 *   .bsl        UTF-8 с BOM, CRLF
 *   .xml        UTF-8 с BOM; переводы строк не трогаем, если в файле уже есть
 *               CRLF - в XML одиночный LF может быть частью значения строки
 *   .ps1        UTF-8 с BOM, CRLF (PowerShell 5.1 иначе читает кириллицу как ANSI)
 *   .md         UTF-8 без BOM (BOM перед frontmatter ломает разбор навыков), CRLF
 */

const BOM = "\uFEFF"

const WRITE_TOOLS = new Set(["write", "edit", "multiedit", "patch", "apply_patch"])

type Rule = {
  bom: boolean
  normalizeNewlines: "always" | "if-no-crlf" | "never"
}

const RULES: Record<string, Rule> = {
  ".bsl": { bom: true, normalizeNewlines: "always" },
  ".xml": { bom: true, normalizeNewlines: "if-no-crlf" },
  ".ps1": { bom: true, normalizeNewlines: "always" },
  ".md": { bom: false, normalizeNewlines: "always" },
}

function toCrlf(text: string): string {
  return text.replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/\n/g, "\r\n")
}

function stripBom(text: string): string {
  return text.startsWith(BOM) ? text.slice(1) : text
}

async function normalizeFile(path: string, rule: Rule): Promise<string | undefined> {
  const original = await readFile(path)
  let text: string
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(original)
  } catch {
    // Не UTF-8: бинарник или чужая кодировка, не трогаем.
    return undefined
  }

  const hasBom = text.startsWith(BOM)
  text = stripBom(text)

  const hasCrlf = text.includes("\r\n")
  const needsNormalize =
    rule.normalizeNewlines === "always" ||
    (rule.normalizeNewlines === "if-no-crlf" && !hasCrlf)

  const normalized = needsNormalize ? toCrlf(text) : text
  const output = rule.bom ? BOM + normalized : normalized

  if (hasBom === rule.bom && normalized === text) {
    return undefined
  }

  await writeFile(path, output, "utf8")

  const changes: string[] = []
  if (hasBom !== rule.bom) changes.push(rule.bom ? "добавлен BOM" : "убран BOM")
  if (needsNormalize && normalized !== text) changes.push("переводы строк -> CRLF")

  return changes.join(", ") || undefined
}

async function logChange(root: string, path: string, changes: string) {
  try {
    const logDir = join(root, "out")
    await mkdir(logDir, { recursive: true })
    const stamp = new Date().toISOString()
    await appendFile(
      join(logDir, "plugin-encoding.log"),
      `${stamp} ${path} - ${changes}\r\n`,
      "utf8",
    )
  } catch {
    // Логирование не должно ломать запись файла.
  }
}

export default Plugin.define({
  id: "1c-encoding",
  async setup(ctx) {
    const root = resolve(ctx.location.directory)

    await ctx.tool.hook("execute.after", async (event) => {
      if (event.status !== "completed") return
      if (!WRITE_TOOLS.has(event.tool)) return

      const input = event.input as Record<string, unknown> | undefined
      const raw = input?.path ?? input?.filePath ?? input?.file
      if (typeof raw !== "string" || raw.length === 0) return

      const full = isAbsolute(raw) ? resolve(raw) : resolve(root, raw)

      // Только файлы этого репозитория, не .git / node_modules / out.
      const normalizedPath = full.replace(/\\/g, "/")
      const normalizedRoot = root.replace(/\\/g, "/")
      if (!normalizedPath.startsWith(normalizedRoot + "/")) return
      const rest = normalizedPath.slice(normalizedRoot.length + 1)
      if (rest.startsWith(".git/") || rest.includes("/node_modules/") || rest.startsWith("out/")) return

      const ext = extname(full).toLowerCase()
      const rule = RULES[ext]
      if (!rule) return

      try {
        const changes = await normalizeFile(full, rule)
        if (changes) await logChange(root, rest, changes)
      } catch (error) {
        console.error(`[1c-encoding] ${full}: ${(error as Error).message}`)
      }
    })
  },
})

---

const fs = require("fs");
const path = require("path");

const root = process.cwd();
const output = path.join(root, "batch-case-purge-sources.txt");

const excludedDirectories = new Set([
    ".git",
    ".idea",
    "target",
    "node_modules",
    "tibco-ws",
    "test",
    "logs",
    "data"
]);

const extensions = new Set([
    ".java",
    ".xml",
    ".yml",
    ".yaml",
    ".sql",
    ".html",
    ".properties"
]);

const files = [];

function scan(directory) {
    for (const entry of fs.readdirSync(directory, {
        withFileTypes: true
    })) {
        const fullPath = path.join(directory, entry.name);

        if (entry.isDirectory()) {
            if (!excludedDirectories.has(entry.name)) {
                scan(fullPath);
            }
            continue;
        }

        if (!extensions.has(path.extname(entry.name))) {
            continue;
        }

        const relativePath = path.relative(root, fullPath);

        const content = fs.readFileSync(fullPath, "utf8")
            .replace(/\r\n/g, "\n")
            .split("\n")
            .filter(line => line.trim() !== "")
            .join("\n");

        files.push(
            `\n${"=".repeat(80)}\n` +
            `FILE: ${relativePath}\n` +
            `${"=".repeat(80)}\n` +
            content
        );
    }
}

scan(root);

fs.writeFileSync(output, files.join("\n"), "utf8");

console.log(`Exported files: ${files.length}`);
console.log(`Output: ${output}`);

#!/usr/bin/env node
// Consulta só leitura a um banco Postgres para o Claude do servidor (servidor MCP por stdio).
//
// Uso: claude mcp add --scope user banco -- node db-mcp.mjs /caminho/db.env
// O db.env tem PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD e PGSSLMODE. Use um usuário do banco SÓ LEITURA:
// a trava de verdade é a do banco. Aqui ainda vai cada consulta numa transação READ ONLY desfeita no fim,
// um comando por vez, com limite de tempo, de linhas e de tamanho. Proíba o Claude de ler o db.env (Read deny).
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { createRequire } from 'node:module';
import { dirname } from 'node:path';

const VERSION = '0.1.0';
const MAX_ROWS = 200;
const MAX_CHARS = 20000;
const TIMEOUT_MS = 5000;

const envFile = process.argv[2] || process.env.SIMPLIDY_DB_ENV;
if (!envFile) {
    console.error('informe o arquivo db.env');
    process.exit(1);
}
const env = Object.fromEntries(readFileSync(envFile, 'utf8').split('\n').filter((l) => l.includes('=') && !l.startsWith('#'))
    .map((l) => [l.slice(0, l.indexOf('=')).trim(), l.slice(l.indexOf('=') + 1).trim()]));

// O pg fica ao lado do db.env (npm install pg na pasta dele) ou instalado junto deste arquivo.
const require = createRequire(import.meta.url);
let pg;
for (const base of [dirname(envFile) + '/db/', dirname(envFile) + '/']) {
    try { pg = createRequire(base)('pg'); break; } catch { /* tenta o próximo */ }
}
pg ??= require('pg');

const pool = new pg.Pool({
    host: env.PGHOST, port: Number(env.PGPORT || 5432), database: env.PGDATABASE, user: env.PGUSER, password: env.PGPASSWORD,
    ssl: (env.PGSSLMODE || 'require') === 'disable' ? false : { rejectUnauthorized: true },
    max: 2, idleTimeoutMillis: 30000, connectionTimeoutMillis: 8000, statement_timeout: TIMEOUT_MS,
});
delete env.PGPASSWORD;

const READ = /^\s*(select|with|explain|show|table|values)\b/i;

async function query(sql) {
    sql = String(sql || '').trim().replace(/;\s*$/, '');
    if (!READ.test(sql)) throw new Error('Só consultas de leitura (SELECT, WITH, EXPLAIN, SHOW).');
    const client = await pool.connect();
    try {
        await client.query('BEGIN READ ONLY');
        await client.query(`SET LOCAL statement_timeout = ${TIMEOUT_MS}`);
        // Com parâmetros (mesmo vazios) o Postgres aceita um comando só: nada de "select 1; outra coisa".
        const result = await client.query({ text: sql, values: [] });
        const rows = result.rows.slice(0, MAX_ROWS);
        let text = JSON.stringify({ rows, total: result.rowCount, truncated: result.rows.length > MAX_ROWS }, null, 1);
        if (text.length > MAX_CHARS) text = text.slice(0, MAX_CHARS) + '\n... (cortado: peça menos colunas ou use LIMIT)';
        return text;
    } finally {
        await client.query('ROLLBACK').catch(() => {});
        client.release();
    }
}

const TOOLS = [
    {
        name: 'consultar-banco',
        description: 'Roda UMA consulta SQL só leitura (Postgres) no banco do sistema da empresa e devolve as linhas em JSON '
            + `(até ${MAX_ROWS} linhas, ${TIMEOUT_MS / 1000} s). Use para entender a configuração da conta de quem escreveu. `
            + 'Sempre filtre pela conta do cliente e use LIMIT. Nunca repasse ao cliente dados de outra conta, senhas, tokens ou nomes internos.',
        inputSchema: { type: 'object', properties: { sql: { type: 'string', description: 'Consulta SELECT/WITH/EXPLAIN' } }, required: ['sql'] },
    },
    {
        name: 'descrever-tabelas',
        description: 'Lista as tabelas do banco e, se informar "tabela", as colunas dela com o tipo.',
        inputSchema: { type: 'object', properties: { tabela: { type: 'string' } } },
    },
];

async function call(name, args) {
    if (name === 'consultar-banco') return query(args?.sql);
    if (name === 'descrever-tabelas') {
        if (args?.tabela) {
            const client = await pool.connect();
            try {
                const r = await client.query("select column_name, data_type, is_nullable from information_schema.columns where table_schema = 'public' and table_name = $1 order by ordinal_position", [String(args.tabela)]);
                return JSON.stringify(r.rows);
            } finally { client.release(); }
        }
        return query("select table_name from information_schema.tables where table_schema = 'public' order by table_name");
    }
    throw new Error(`ferramenta desconhecida: ${name}`);
}

const send = (message) => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n');

createInterface({ input: process.stdin }).on('line', async (line) => {
    let msg;
    try { msg = JSON.parse(line); } catch { return; }
    const { id, method, params } = msg;
    if (id === undefined) return; // notificações
    try {
        if (method === 'initialize') {
            send({ id, result: { protocolVersion: params?.protocolVersion || '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'banco', version: VERSION } } });
        } else if (method === 'tools/list') {
            send({ id, result: { tools: TOOLS } });
        } else if (method === 'tools/call') {
            try {
                send({ id, result: { content: [{ type: 'text', text: await call(params?.name, params?.arguments) }] } });
            } catch (error) {
                send({ id, result: { isError: true, content: [{ type: 'text', text: `Erro: ${error.message}` }] } });
            }
        } else if (method === 'ping') {
            send({ id, result: {} });
        } else {
            send({ id, error: { code: -32601, message: `método desconhecido: ${method}` } });
        }
    } catch (error) {
        send({ id, error: { code: -32603, message: error.message } });
    }
});
process.stdin.on('end', () => pool.end().finally(() => process.exit(0)));

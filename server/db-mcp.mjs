#!/usr/bin/env node
// Consulta só leitura ao banco do sistema da empresa para o Claude do servidor (servidor MCP por stdio).
// Bancos: Postgres (DB_DRIVER=postgres, padrão; npm install pg) e MySQL/MariaDB (DB_DRIVER=mysql; npm install mysql2).
//
// Uso: claude mcp add --scope user banco -- node db-mcp.mjs /caminho/db.env
// O db.env tem DB_DRIVER, DB_HOST, DB_PORT, DB_DATABASE, DB_USERNAME, DB_PASSWORD e DB_SSL (require|disable).
// Também aceita os nomes do Postgres (PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD, PGSSLMODE). Use um usuário do banco SÓ LEITURA:
// a trava de verdade é a do banco. Aqui ainda vai cada consulta numa transação READ ONLY desfeita no fim,
// um comando por vez, com limite de tempo, de linhas e de tamanho. Proíba o Claude de ler o db.env (Read deny).
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { createRequire } from 'node:module';
import { dirname } from 'node:path';

const VERSION = '0.2.0';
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

const cfg = {
    driver: (env.DB_DRIVER || 'postgres').toLowerCase(),
    host: env.DB_HOST || env.PGHOST,
    port: Number(env.DB_PORT || env.PGPORT || 0) || undefined,
    database: env.DB_DATABASE || env.PGDATABASE,
    user: env.DB_USERNAME || env.PGUSER,
    password: env.DB_PASSWORD || env.PGPASSWORD,
    ssl: (env.DB_SSL || env.PGSSLMODE || 'require') !== 'disable',
};
delete env.PGPASSWORD;
delete env.DB_PASSWORD;

// O pacote do banco fica na pasta db/ ao lado do db.env (npm install pg ou mysql2 lá) ou junto deste arquivo.
function load(name) {
    for (const base of [dirname(envFile) + '/db/', dirname(envFile) + '/', import.meta.url]) {
        try { return createRequire(base)(name); } catch { /* tenta o próximo */ }
    }
    throw new Error(`instale o pacote ${name} (npm install ${name}) na pasta ${dirname(envFile)}/db`);
}

const READ = /^\s*(select|with|explain|show|table|values|describe|desc)\b/i;
const pack = (rows) => {
    const list = rows.slice(0, MAX_ROWS);
    let text = JSON.stringify({ rows: list, total: rows.length, truncated: rows.length > MAX_ROWS }, null, 1);
    if (text.length > MAX_CHARS) text = text.slice(0, MAX_CHARS) + '\n... (cortado: peça menos colunas ou use LIMIT)';
    return text;
};

let db;
if (['mysql', 'mariadb'].includes(cfg.driver)) {
    const mysql = load('mysql2/promise');
    // multipleStatements fica desligado (padrão): um comando por vez.
    const pool = mysql.createPool({ host: cfg.host, port: cfg.port || 3306, database: cfg.database, user: cfg.user, password: cfg.password,
        ssl: cfg.ssl ? { rejectUnauthorized: true } : undefined, connectionLimit: 2, connectTimeout: 8000, multipleStatements: false, dateStrings: true });
    db = {
        name: 'MySQL/MariaDB',
        async query(sql, params = []) {
            const conn = await pool.getConnection();
            try {
                await conn.query('SET SESSION TRANSACTION READ ONLY');
                await conn.query('START TRANSACTION READ ONLY');
                const [rows] = await conn.query({ sql, values: params, timeout: TIMEOUT_MS });
                return Array.isArray(rows) ? rows : [rows];
            } finally {
                await conn.query('ROLLBACK').catch(() => {});
                conn.release();
            }
        },
        tables: "select table_name from information_schema.tables where table_schema = database() order by table_name",
        columns: "select column_name, data_type, is_nullable from information_schema.columns where table_schema = database() and table_name = ? order by ordinal_position",
        end: () => pool.end(),
    };
} else if (['postgres', 'postgresql', 'pgsql', 'pg'].includes(cfg.driver)) {
    const pg = load('pg');
    const pool = new pg.Pool({ host: cfg.host, port: cfg.port || 5432, database: cfg.database, user: cfg.user, password: cfg.password,
        ssl: cfg.ssl ? { rejectUnauthorized: true } : false, max: 2, idleTimeoutMillis: 30000, connectionTimeoutMillis: 8000, statement_timeout: TIMEOUT_MS });
    db = {
        name: 'Postgres',
        async query(sql, params = []) {
            const client = await pool.connect();
            try {
                await client.query('BEGIN READ ONLY');
                await client.query(`SET LOCAL statement_timeout = ${TIMEOUT_MS}`);
                // Protocolo estendido: o Postgres aceita um comando só (nada de "select 1; commit; delete ...").
                const result = await client.query({ text: sql, values: params, queryMode: 'extended' });
                return result.rows;
            } finally {
                await client.query('ROLLBACK').catch(() => {});
                client.release();
            }
        },
        tables: "select table_name from information_schema.tables where table_schema = 'public' order by table_name",
        columns: "select column_name, data_type, is_nullable from information_schema.columns where table_schema = 'public' and table_name = $1 order by ordinal_position",
        end: () => pool.end(),
    };
} else {
    console.error(`DB_DRIVER não suportado: ${cfg.driver} (use postgres ou mysql)`);
    process.exit(1);
}

async function query(sql) {
    sql = String(sql || '').trim().replace(/;\s*$/, '');
    if (!READ.test(sql)) throw new Error('Só consultas de leitura (SELECT, WITH, EXPLAIN, SHOW).');
    return pack(await db.query(sql));
}

const TOOLS = [
    {
        name: 'consultar-banco',
        description: `Roda UMA consulta SQL só leitura (${db.name}) no banco do sistema da empresa e devolve as linhas em JSON `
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
        return args?.tabela ? JSON.stringify(await db.query(db.columns, [String(args.tabela)])) : pack(await db.query(db.tables));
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
process.stdin.on('end', () => Promise.resolve(db.end()).finally(() => process.exit(0)));

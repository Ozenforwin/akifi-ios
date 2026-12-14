// The agent's tools as an MCP server over stdio, so that the eval can run a
// model through the `claude` command line when there is no API key here.
//   deno run --allow-read --allow-write --allow-env eval/mcp.ts <case id> <log file>
import { CASES } from './questions.ts';
import { fixture } from '../fixture.ts';
import { ToolBox, TOOLS } from '../tools.ts';

const [id, logFile] = Deno.args;
const box = new ToolBox(CASES.find((c) => c.id === id)?.data ?? fixture());
const results: string[] = [];
const send = (msg: unknown) => Deno.stdout.writeSync(new TextEncoder().encode(JSON.stringify(msg) + '\n'));

let buffer = '';
for await (const chunk of Deno.stdin.readable.pipeThrough(new TextDecoderStream())) {
  buffer += chunk;
  for (let i = buffer.indexOf('\n'); i >= 0; i = buffer.indexOf('\n')) {
    const line = buffer.slice(0, i).trim();
    buffer = buffer.slice(i + 1);
    if (!line) continue;
    const { id: rid, method, params } = JSON.parse(line);
    if (rid === undefined) continue;
    if (method === 'initialize') {
      send({ jsonrpc: '2.0', id: rid, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'akifi', version: '1' } } });
    } else if (method === 'tools/list') {
      send({ jsonrpc: '2.0', id: rid, result: { tools: TOOLS.map((t) => ({ name: t.name, description: t.description, inputSchema: t.input_schema })) } });
    } else if (method === 'tools/call') {
      const r = box.run(params.name, params.arguments);
      results.push(r.text);
      Deno.writeTextFileSync(logFile, JSON.stringify({ calls: box.calls, results, prepared: box.prepared }));
      send({ jsonrpc: '2.0', id: rid, result: { content: [{ type: 'text', text: r.text }], isError: r.isError } });
    } else {
      send({ jsonrpc: '2.0', id: rid, error: { code: -32601, message: 'unknown method' } });
    }
  }
}

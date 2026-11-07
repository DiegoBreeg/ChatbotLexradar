import { getConfig } from '../config.js';
import { ActivationService } from './service.js';

try {
  const [command, ...args] = process.argv.slice(2);
  const options = {};
  for (let i = 0; i < args.length; i += 2) {
    if (!['--label', '--expires-minutes', '--installation-id'].includes(args[i]) || args[i + 1] === undefined || options[args[i]] !== undefined) throw new Error('Argumentos invalidos.');
    options[args[i]] = args[i + 1];
  }
  const service = new ActivationService({ dataDir: getConfig().dataDir }).load();
  if (command === 'issue') {
    if (!process.stdout.isTTY) throw new Error('Emita o codigo em um terminal interativo; nao redirecione para logs.');
    const result = service.issue({ label: options['--label'] || '', expiresInMinutes: Number(options['--expires-minutes'] || 60) });
    process.stdout.write(`Codigo de uso unico: ${result.code}\nExpira em: ${result.expiresAt}\n`);
  } else if (command === 'revoke') {
    if (!service.revoke(options['--installation-id'])) throw new Error('Instalacao nao encontrada.');
    process.stdout.write('Instalacao revogada.\n');
  } else if (command === 'list') process.stdout.write(JSON.stringify(service.list(), null, 2) + '\n');
  else throw new Error('Uso: node src/activation/cli.js issue [--label NOME] [--expires-minutes 60] | list | revoke --installation-id ID');
} catch (error) { process.stderr.write(`${error.message}\n`); process.exitCode = 1; }

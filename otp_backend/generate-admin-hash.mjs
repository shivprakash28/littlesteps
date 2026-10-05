import { stdin, stdout } from 'node:process';
import { hashAdminPassword } from './central_api.mjs';

if (!stdin.isTTY || !stdin.setRawMode) throw new Error('Run this in an interactive terminal.');
stdout.write('Admin password (hidden): ');
stdin.setRawMode(true);
stdin.resume();
let password = '';
stdin.on('data', (chunk) => {
  for (const character of chunk.toString('utf8')) {
    if (character === '\u0003') { stdout.write('\nCancelled.\n'); process.exit(1); }
    if (character === '\r' || character === '\n') {
      stdin.setRawMode(false);
      stdin.pause();
      stdout.write('\n');
      if (password.length < 12) {
        process.stderr.write('Use at least 12 characters.\n');
        process.exitCode = 1;
      } else {
        process.stdout.write(`${hashAdminPassword(password)}\n`);
      }
      password = '';
      return;
    }
    if (character === '\u007f') password = password.slice(0, -1);
    else if (character >= ' ') password += character;
  }
});

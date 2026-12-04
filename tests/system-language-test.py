"""Check translated helpers without executing installers or service scripts."""
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[1]
modules = [
    'installer/ipfs-installer.sh', 'node/daemon.sh', 'repo/init.sh',
    'gateway/RPC.sh', 'gateway/path+RPC.sh', 'gateway/path.sh',
    'gateway/disable.sh', 'gateway/caddy-installer.sh',
    'status/services.sh', 'uninstaller/uninstaller-ipfs.sh',
    'uninstaller/uninstaller-caddy.sh', 'lib/caddy-guard.sh',
]


def extract_function(text, name):
    lines = text.splitlines()
    for index, line in enumerate(lines):
        if line.startswith(name + '() {'):
            if line.rstrip().endswith('}'):
                return line
            end = next(i for i in range(index + 1, len(lines)) if lines[i] == '}')
            return '\n'.join(lines[index:end + 1])
    raise AssertionError('Missing function: ' + name)


def check_confirmation(function, name, accepted):
    # Only the extracted read/test helper runs, never the module's top level.
    for answer in ['y', 'Y', 'n', 'N', '', 's', 'S', '\x1b', 'YES', 'yes', 'SÍ']:
        script = ('source "' + str(root / 'lib/confirm.sh') + '"\n'
                  'YELLOW=""; NC=""; RED=""\n' + function + '\n' + name + ' Test\n')
        result = subprocess.run(['bash', '-c', script], input=answer + '\n',
                                text=True, capture_output=True, timeout=3)
        assert (result.returncode == 0) == (answer in accepted), (name, answer, result)


for module in modules:
    text = (root / module).read_text()
    assert '[s/N]' not in text, module
    # Comments/config templates can remain Spanish; application output cannot.
    for line in text.splitlines():
        stripped = line.lstrip()
        if re.match(r'(banner|info|warn|error|removed|echo|printf|read)\b', stripped):
            assert not re.search('[áéíóúñÁÉÍÓÚÑ¿¡]', line), (module, line)
    if re.search(r'^confirm\(\)', text, re.M):
        check_confirmation(extract_function(text, 'confirm'), 'confirm', {'y', 'Y'})

for module, name in [('uninstaller/uninstaller-ipfs.sh', 'confirm_keyword'),
                     ('uninstaller/uninstaller-caddy.sh', 'confirm_final')]:
    check_confirmation(extract_function((root / module).read_text(), name), name, {'YES'})

uninstaller = (root / 'uninstaller/uninstaller-ipfs.sh').read_text()
checks = re.findall(r'\[\[ "\$\{DEL_(REPO|SERVICE),,\}" == "([^"]+)" \]\]', uninstaller)
assert len(checks) == 4 and all(value == 'y' for _, value in checks), checks

repo = (root / 'repo/init.sh').read_text()
assert repo.count('"${s_prof,,}" == "y"') == 2

# Exercise only credential input, with entirely fictitious values.
for module in ['gateway/RPC.sh', 'gateway/path+RPC.sh']:
    function = extract_function((root / module).read_text(), 'ask_credentials')
    script = ('warn() { printf "%s\\n" "$1"; }\n' + function +
              '\nask_credentials\nprintf "%s|%s|%s" "$DOMAIN" "$RPC_USER" "$RPC_PASS"\n')
    result = subprocess.run(['bash', '-c', script],
        input='rpc.example.test\nfake-user\nfake\\password\nfake\\password\n',
        text=True, capture_output=True, timeout=3)
    assert result.returncode == 0
    assert result.stdout.endswith('rpc.example.test|fake-user|fake\\password'), result

main = (root / 'main.sh').read_text()
assert '(credentials hidden)' not in main
assert 'connection_context+=" | Domain: $TEMP_DOMAIN"' in main
print('OK: English system messages, Y/N helpers, strict YES uninstall confirmation and credential input; no system operations executed.')

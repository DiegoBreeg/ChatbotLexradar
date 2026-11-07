#!/usr/bin/env bash
# Cold restore only. Default: validate and plan. Never starts containers, pulls
# images, changes firewall/SSH or enables sending. Run on the NEW host as root:
#   migration-restore.sh /private/bundle --expected-host NEW_HOSTNAME
#   migration-restore.sh /private/bundle --expected-host NEW_HOSTNAME --apply
set -euo pipefail
umask 077
exec python3 - "$@" <<'PY'
import argparse
import fcntl
import hashlib
import json
import os
import platform
import posixpath
import re
import socket
import stat
import subprocess
import sys
import tarfile
from pathlib import Path

PROJECT = 'lexradar-whatsapp'
APP = Path('/opt/lexradar-bot/app')
SERVICES = {'bot', 'evolution', 'postgres', 'redis', 'gateway'}
VOLUMES = {'bot_data', 'evolution_instances', 'postgres_data', 'redis_data', 'gateway_data', 'gateway_config'}
FLAGS = ('DISPATCH_ENABLED', 'ATTENDANCE_ENABLED', 'PANEL_RETENTION_ENABLED')
SECRETS = ('POSTGRES_PASSWORD', 'REDIS_PASSWORD', 'EVOLUTION_API_KEY', 'BOT_ADMIN_TOKEN', 'BOT_BRIDGE_TOKEN', 'EVOLUTION_WEBHOOK_SECRET')
DIGEST = re.compile(r'sha256:[a-f0-9]{64}\Z')
HEX = re.compile(r'[a-f0-9]{64}\Z')

class RestoreError(Exception):
    pass

def require(condition, message):
    if not condition:
        raise RestoreError(message)

def command(args, optional=False):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if result.returncode:
        if optional:
            return None
        raise RestoreError('A required local command failed; no command output or private configuration is printed.')
    return result.stdout.strip()

def docker_json(args):
    return json.loads(command(['docker', *args]))

def regular(path, directory=False):
    info = path.lstat()
    require(not stat.S_ISLNK(info.st_mode) and path.resolve() == path, 'Unsupported linked filesystem path.')
    require(stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode), 'Unsupported filesystem entry.')
    return info

def archive_path(value, root=False):
    require(isinstance(value, str) and value and '\\' not in value and '\x00' not in value and not value.startswith('/'), 'Unsafe archive member path.')
    require('..' not in value.split('/'), 'Archive traversal is not allowed.')
    name = '/'.join(part for part in value.split('/') if part not in ('', '.'))
    require(bool(name) or root, 'Empty archive member path.')
    return name

def link_target(member, hard=False):
    value = member.linkname
    require(value and '\\' not in value and '\x00' not in value and not value.startswith('/'), 'Unsafe archive link.')
    if hard:
        return archive_path(value)
    target = posixpath.normpath(posixpath.join(posixpath.dirname(archive_path(member.name)), value))
    require(target != '..' and not target.startswith('../') and not target.startswith('/'), 'Archive link escapes its root.')
    return '' if target == '.' else target

def inspect_tar(path, expected_root=None, links=True):
    entries = {}
    with tarfile.open(path, mode='r:') as archive:
        for member in archive:
            name = archive_path(member.name, root=True)
            require(name not in entries, 'Duplicate archive member path.')
            require(member.isdir() or member.isfile() or member.issym() or member.islnk(), 'Unsupported archive entry type.')
            require(name or member.isdir(), 'Invalid archive root entry.')
            require(member.uid >= 0 and member.gid >= 0, 'Invalid archive numeric ownership.')
            if not links:
                require(not member.issym() and not member.islnk(), 'Image archive must not contain filesystem links.')
            entries[name] = member
    def resolve(name, seen=frozenset()):
        components = name.split('/') if name else []
        for index in range(len(components)):
            prefix = '/'.join(components[:index + 1])
            item = entries.get(prefix)
            if item and item.issym():
                require(prefix not in seen, 'Cyclic archive symlink.')
                target = link_target(item)
                rest = '/'.join(components[index + 1:])
                return resolve('/'.join(part for part in (target, rest) if part), seen | {prefix})
        return name
    for name, member in entries.items():
        parts = name.split('/') if name else []
        for index in range(1, len(parts)):
            ancestor = entries.get('/'.join(parts[:index]))
            require(not ancestor or ancestor.isdir(), 'Archive writes beneath a non-directory or link.')
        if member.issym():
            require(resolve(link_target(member), {name}) in entries, 'Archive symlink target is missing.')
        if member.islnk():
            target = link_target(member, hard=True)
            seen = {name}
            while target in entries and entries[target].islnk():
                require(target not in seen, 'Cyclic archive hardlink.')
                seen.add(target)
                target = link_target(entries[target], hard=True)
            require(target in entries and entries[target].isfile(), 'Archive hardlink must target an internal regular file.')
    if expected_root is not None:
        root = entries.get('')
        require(root is not None and root.isdir(), 'Archive root metadata is missing.')
        require((root.uid, root.gid, root.mode & 0o7777) == (expected_root['uid'], expected_root['gid'], expected_root['mode']), 'Archive root differs from recorded ownership.')
    return entries

def small_member(path, entries, name, maximum=16 * 1024 * 1024):
    member = entries.get(name)
    require(member is not None and member.isfile() and member.size <= maximum, 'A required archive metadata file is missing or oversized.')
    with tarfile.open(path, mode='r:') as archive:
        return archive.extractfile(member).read()

def root_metadata(value):
    require(isinstance(value, dict), 'Missing root metadata.')
    for field in ('uid', 'gid', 'mode', 'files', 'directories', 'links'):
        require(type(value.get(field)) is int and value[field] >= 0, 'Invalid numeric root metadata.')
    require(value['mode'] <= 0o7777 and value['uid'] <= 2**32 - 1 and value['gid'] <= 2**32 - 1, 'Unsupported root ownership.')
    return value

def parse_env(data):
    result = {}
    for raw in data.decode('utf-8-sig').splitlines():
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        match = re.fullmatch(r'(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)', line)
        require(match is not None, 'Private environment contains an unsupported line.')
        key, value = match.groups()
        value = value.split(' #', 1)[0].strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
            value = value[1:-1]
        require(key not in result, 'Private environment has duplicate keys.')
        result[key] = value
    require(all(len(result.get(key, '')) >= 16 for key in SECRETS), 'Private environment is missing required credentials.')
    require(all(result.get(key, 'false') == 'false' for key in FLAGS), 'Sending and retention must be disabled in the bundle.')
    return result

def runtime_env(runtime):
    values = {}
    for item in runtime.get('Config', {}).get('Env', []):
        key, separator, value = item.partition('=')
        require(separator and key not in values, 'Runtime environment has duplicate or invalid keys.')
        values[key] = value
    return values

def main():
    parser = argparse.ArgumentParser(description='Validate or cold-restore a private LexRadar migration bundle; never starts containers.')
    parser.add_argument('bundle')
    parser.add_argument('--expected-host', required=True)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    require(os.geteuid() == 0, 'Run as root to preserve numeric ownership.')
    require(re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]{0,252}', args.expected_host) is not None, 'Pass the explicit destination OS hostname.')
    require(socket.gethostname().rstrip('.').lower() == args.expected_host.rstrip('.').lower(), 'Destination hostname does not match --expected-host.')
    require('GNU tar' in command(['tar', '--version']), 'GNU tar is required for numeric ownership restoration.')
    bundle = Path(os.path.abspath(args.bundle))
    info = regular(bundle, directory=True)
    require(info.st_uid == 0 and info.st_mode & 0o077 == 0, 'Migration bundle must be root-owned and private.')
    require(not (bundle == APP or APP in bundle.parents), 'Bundle must be outside the restore destination.')
    actual_files = set()
    for directory, children, files in os.walk(bundle, followlinks=False):
        for child in children:
            regular(Path(directory) / child, directory=True)
        for filename in files:
            path = Path(directory) / filename
            file_info = regular(path)
            require(file_info.st_nlink == 1, 'Bundle files must not have external hardlinks.')
            actual_files.add(path.relative_to(bundle).as_posix())
    require({'COMPLETE', 'SHA256SUMS', 'MIGRATION-MANIFEST.json'} <= actual_files, 'Incomplete migration bundle.')
    require((bundle / 'COMPLETE').stat().st_size < 8192 and (bundle / 'COMPLETE').read_text().startswith('Cold migration export complete at '), 'Export completion marker is invalid.')
    checksums = {}
    for line in (bundle / 'SHA256SUMS').read_text().splitlines():
        match = re.fullmatch(r'([a-fA-F0-9]{64}) [ *](.+)', line)
        require(match is not None, 'Invalid checksum manifest entry.')
        name = archive_path(match[2])
        require(name not in checksums, 'Duplicate checksum manifest entry.')
        checksums[name] = match[1].lower()
    require(set(checksums) == actual_files - {'COMPLETE', 'SHA256SUMS'}, 'Checksum manifest does not cover the exact bundle.')
    verified_files = {}
    for name, digest in checksums.items():
        path = bundle / name
        hash_value = hashlib.sha256()
        with path.open('rb') as stream:
            for chunk in iter(lambda: stream.read(8 * 1024 * 1024), b''):
                hash_value.update(chunk)
        require(hash_value.hexdigest() == digest, 'Migration checksum mismatch.')
        verified_files[name] = path.stat()
    manifest = json.loads((bundle / 'MIGRATION-MANIFEST.json').read_text())
    require(manifest.get('schemaVersion') == 1 and manifest.get('kind') == 'cold-migration-export', 'Unsupported migration manifest schema.')
    require(manifest.get('productionServicesStarted') is False and manifest.get('restoreMustKeepOnlyOneEvolutionActive') is True and manifest.get('logicalDump') is False, 'Bundle is not an approved cold export.')
    require(manifest.get('architecture') == platform.machine(), 'Source and destination architectures differ.')
    require((bundle / 'metadata/architecture.txt').read_text().strip() == manifest['architecture'] and (bundle / 'metadata/docker-version.txt').read_text().strip() == manifest.get('dockerVersion'), 'Source platform metadata differs from manifest.')
    services = manifest.get('services', [])
    volumes = manifest.get('volumes', [])
    require(isinstance(services, list) and len(services) == 5 and {item.get('service') for item in services} == SERVICES, 'Expected exactly five unique services.')
    require(isinstance(volumes, list) and len(volumes) == 6 and {item.get('key') for item in volumes} == VOLUMES, 'Expected exactly six unique volumes.')
    service_map = {item['service']: item for item in services}
    volume_map = {item['key']: item for item in volumes}
    expected_images = set()
    aliases = {}
    for item in services:
        require(HEX.fullmatch(item.get('containerId', '')) and DIGEST.fullmatch(item.get('imageId', '')), 'Invalid service identity.')
        reference = item.get('imageReference', '')
        require(re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9./_:@-]*', reference) is not None and '@' not in reference, 'Unsupported local image reference; no remote resolution is allowed.')
        require(item.get('state') in ('exited', 'created'), 'Source services were not stopped.')
        require(reference not in aliases or aliases[reference] == item['imageId'], 'Conflicting service image aliases.')
        if reference != item['imageId']:
            aliases[reference] = item['imageId']
        expected_images.add(item['imageId'])
        runtime = json.loads((bundle / f"metadata/runtime-{item['service']}.json").read_text())
        require(isinstance(runtime, list) and len(runtime) == 1, 'Invalid private runtime metadata.')
        runtime = runtime[0]
        require(runtime.get('Id') == item['containerId'] and runtime.get('Image') == item['imageId'] and runtime.get('Config', {}).get('Image') == reference and runtime.get('State', {}).get('Status') == item['state'], 'Runtime metadata differs from manifest identities.')
        item['_environment'] = runtime_env(runtime)
    previous = manifest.get('previousBotImage')
    require(previous is None or DIGEST.fullmatch(previous), 'Invalid previous bot image identity.')
    require(((bundle / 'metadata/previous-bot-image.txt').read_text().strip() or None) == previous, 'Previous bot image metadata differs.')
    if previous:
        expected_images.add(previous)
        require(aliases.get('lexradar-whatsapp-bot:before-expansion-20261104', previous) == previous, 'Previous bot image alias conflicts with a service.')
        aliases['lexradar-whatsapp-bot:before-expansion-20261104'] = previous
    require(aliases.get('lexradar-whatsapp-bot:latest', service_map['bot']['imageId']) == service_map['bot']['imageId'], 'Latest bot image alias conflicts with a service.')
    aliases['lexradar-whatsapp-bot:latest'] = service_map['bot']['imageId']
    application = manifest.get('application', {})
    require(application.get('archive') == 'application.tar' and application.get('includesPrivateConfiguration') is True and application.get('includesDownloads') is True and manifest.get('imagesArchive') == 'images.tar', 'Unsupported application/image archive layout.')
    app_root = root_metadata(application.get('root'))
    require(json.loads((bundle / 'metadata/app-root.json').read_text()) == app_root, 'Application ownership metadata differs.')
    app_entries = inspect_tar(bundle / 'application.tar', app_root)
    environment_bytes = small_member(bundle / 'application.tar', app_entries, 'deploy/.env')
    environment = parse_env(environment_bytes)
    release = json.loads(small_member(bundle / 'application.tar', app_entries, 'RELEASE-MANIFEST.json'))
    require(release.get('schemaVersion') == 1 and isinstance(release.get('files'), list), 'Release manifest is missing or invalid.')
    require(all(service_map['bot']['_environment'].get(key) == 'false' for key in FLAGS), 'Source runtime sending or retention was enabled.')
    for key in ('BOT_ADMIN_TOKEN', 'BOT_BRIDGE_TOKEN', 'EVOLUTION_API_KEY', 'EVOLUTION_WEBHOOK_SECRET'):
        require(service_map['bot']['_environment'].get(key) == environment[key], 'Private bot credentials differ from exported configuration.')
    require(service_map['postgres']['_environment'].get('POSTGRES_PASSWORD') == environment['POSTGRES_PASSWORD'] and service_map['redis']['_environment'].get('REDIS_PASSWORD') == environment['REDIS_PASSWORD'] and service_map['evolution']['_environment'].get('AUTHENTICATION_API_KEY') == environment['EVOLUTION_API_KEY'], 'Private provider credentials differ from exported configuration.')
    for key, item in volume_map.items():
        require(item.get('name') == f'{PROJECT}_{key}' and item.get('archive') == f'volumes/{key}.tar', 'Unsupported volume identity or archive path.')
        source_volume = json.loads((bundle / f'metadata/volume-{key}.json').read_text())
        require(isinstance(source_volume, list) and len(source_volume) == 1 and source_volume[0].get('Name') == item['name'] and source_volume[0].get('Driver') == 'local' and not source_volume[0].get('Options'), 'Source volume metadata has an unsupported identity or driver.')
        root = root_metadata(item.get('root'))
        require(json.loads((bundle / f'metadata/{key}-root.json').read_text()) == root, 'Volume ownership metadata differs.')
        entries = inspect_tar(bundle / item['archive'], root)
        if key == 'bot_data':
            activation = json.loads(small_member(bundle / item['archive'], entries, 'connector-activation/credentials.json'))
            require(activation.get('schemaVersion') == 1 and isinstance(activation.get('codes'), list) and isinstance(activation.get('installations'), list), 'Invalid private activation registry schema.')
            require(all(re.fullmatch(r'[A-Za-z0-9_-]{16,128}', installed.get('installationId', '')) and HEX.fullmatch(installed.get('adminHash', '')) and HEX.fullmatch(installed.get('bridgeHash', '')) for installed in activation['installations']), 'Invalid preserved activation credential hashes.')
            require(all(HEX.fullmatch(code.get('codeHash', '')) and type(code.get('expiresAt')) in (int, float) for code in activation['codes']), 'Invalid pending activation metadata.')
    image_entries = inspect_tar(bundle / 'images.tar', links=False)
    found_images = set()
    if 'manifest.json' in image_entries:
        image_manifest = json.loads(small_member(bundle / 'images.tar', image_entries, 'manifest.json'))
        require(isinstance(image_manifest, list), 'Invalid local Docker image manifest.')
        for item in image_manifest:
            config_name = archive_path(item.get('Config', ''))
            config = small_member(bundle / 'images.tar', image_entries, config_name)
            found_images.add('sha256:' + hashlib.sha256(config).hexdigest())
            image_config = json.loads(config)
            require(image_config.get('os') == 'linux' and image_config.get('architecture') == {'x86_64': 'amd64', 'aarch64': 'arm64'}.get(platform.machine(), platform.machine()), 'Unsupported image platform.')
            require(all(archive_path(layer) in image_entries for layer in item.get('Layers', [])), 'An image layer is missing.')
    if 'index.json' in image_entries:
        legacy_images = found_images
        found_images = set()
        def oci_descriptor(descriptor, depth=0):
            require(depth <= 8 and DIGEST.fullmatch(descriptor.get('digest', '')), 'Unsupported OCI image descriptor.')
            raw = small_member(bundle / 'images.tar', image_entries, 'blobs/sha256/' + descriptor['digest'][7:])
            require(hashlib.sha256(raw).hexdigest() == descriptor['digest'][7:], 'OCI descriptor checksum mismatch.')
            value = json.loads(raw)
            if 'manifests' in value:
                for child in value['manifests']:
                    oci_descriptor(child, depth + 1)
            else:
                config = value.get('config', {})
                require(DIGEST.fullmatch(config.get('digest', '')), 'Missing OCI image config.')
                data = small_member(bundle / 'images.tar', image_entries, 'blobs/sha256/' + config['digest'][7:])
                require(hashlib.sha256(data).hexdigest() == config['digest'][7:], 'OCI image config checksum mismatch.')
                image_config = json.loads(data)
                require(image_config.get('os') == 'linux' and image_config.get('architecture') == {'x86_64': 'amd64', 'aarch64': 'arm64'}.get(platform.machine(), platform.machine()), 'Unsupported OCI image platform.')
                found_images.add(config['digest'])
        index = json.loads(small_member(bundle / 'images.tar', image_entries, 'index.json'))
        for descriptor in index.get('manifests', []):
            oci_descriptor(descriptor)
        if 'manifest.json' in image_entries:
            require(legacy_images == found_images, 'Docker and OCI image manifests disagree.')
    require(found_images == expected_images, 'Image archive does not contain exactly the recorded image identities.')
    docker_info = docker_json(['info', '--format', '{{json .}}'])
    require(docker_info.get('OSType') == 'linux', 'Destination Docker must run Linux containers.')
    docker_root = Path(docker_info['DockerRootDir'])
    regular(docker_root, directory=True)
    def empty_destination(path):
        if path.exists() or path.is_symlink():
            regular(path, directory=True)
            require(not any(path.iterdir()), 'Restore destination is not empty; no files will be overwritten.')
        parent = path.parent
        while not parent.exists():
            parent = parent.parent
        regular(parent, directory=True)
    empty_destination(APP)
    def volume_location(name):
        records = docker_json(['volume', 'inspect', name])
        require(len(records) == 1 and records[0].get('Name') == name and records[0].get('Driver') == 'local' and not records[0].get('Options'), 'Unsupported destination volume driver or options.')
        path = Path(records[0]['Mountpoint'])
        require(path == docker_root / 'volumes' / name / '_data', 'Unexpected destination volume mountpoint.')
        empty_destination(path)
        return path
    existing_volumes = set(command(['docker', 'volume', 'ls', '--format', '{{.Name}}']).splitlines())
    for item in volumes:
        if item['name'] in existing_volumes:
            volume_location(item['name'])
    def no_attached_containers():
        for container in command(['docker', 'ps', '--all', '--quiet']).splitlines():
            identity = docker_json(['inspect', '--format', '{{json .Config.Labels}}', container]) or {}
            require(identity.get('com.docker.compose.project') != PROJECT, 'Destination still has containers from this application project.')
            for mount in docker_json(['inspect', '--format', '{{json .Mounts}}', container]):
                require(mount.get('Name') not in {item['name'] for item in volumes}, 'A container is attached to a destination volume.')
                if mount.get('Type') == 'bind':
                    source = Path(mount['Source'])
                    require(source != APP and source not in APP.parents and APP not in source.parents, 'A container has an overlapping application bind mount.')
    no_attached_containers()
    for reference, image in aliases.items():
        current = command(['docker', 'image', 'inspect', '--format', '{{.Id}}', reference], optional=True)
        require(current is None or current == image, 'An existing image alias points to different content; refusing to overwrite it.')
    if not args.apply:
        print(json.dumps({'mode': 'plan', 'checksumsVerified': len(checksums), 'archivesVerified': 8, 'services': 5, 'volumes': 6, 'exactImages': len(expected_images), 'destinationEmpty': True, 'sendingDisabled': True, 'containersStarted': 0, 'networkOperations': 0}))
        return
    APP.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock_file = APP.parent / '.migration-restore.lock'
    lock = os.open(lock_file, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    no_attached_containers()
    empty_destination(APP)
    def unchanged(name):
        before = verified_files[name]
        after = regular(bundle / name)
        require((before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns) == (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns), 'Bundle changed after validation.')
    unchanged('images.tar')
    command(['docker', 'image', 'load', '--input', str(bundle / 'images.tar')])
    for image in expected_images:
        require(command(['docker', 'image', 'inspect', '--format', '{{.Id}}', image]) == image, 'Loaded image identity differs.')
    for reference, image in aliases.items():
        command(['docker', 'image', 'tag', image, reference])
        require(command(['docker', 'image', 'inspect', '--format', '{{.Id}}', reference]) == image, 'Local image retag verification failed.')
    def extract(name, target, root):
        unchanged(name)
        empty_destination(target)
        target.mkdir(mode=0o700, parents=True, exist_ok=True)
        command(['tar', '--extract', '--file', str(bundle / name), '--directory', str(target), '--numeric-owner', '--same-owner', '--same-permissions', '--delay-directory-restore'])
        os.chown(target, root['uid'], root['gid'])
        os.chmod(target, root['mode'])
    extract('application.tar', APP, app_root)
    private_env = APP / 'deploy/.env'
    restored_env = parse_env(private_env.read_bytes())
    missing = [key for key in FLAGS if key not in restored_env]
    if missing:
        with private_env.open('ab') as stream:
            stream.write(('\n' + '\n'.join(key + '=false' for key in missing) + '\n').encode())
            stream.flush()
            os.fsync(stream.fileno())
    os.chmod(private_env, 0o600)
    for item in volumes:
        no_attached_containers()
        if item['name'] not in existing_volumes:
            command(['docker', 'volume', 'create', '--driver', 'local', item['name']])
        target = volume_location(item['name'])
        extract(item['archive'], target, item['root'])
    require(all(parse_env(private_env.read_bytes()).get(key) == 'false' for key in FLAGS), 'Restored sending controls are not disabled.')
    print(json.dumps({'mode': 'apply', 'restored': True, 'services': 5, 'volumes': 6, 'exactImages': len(expected_images), 'credentialsPreserved': True, 'sendingDisabled': True, 'containersStarted': 0, 'networkOperations': 0, 'firewallAndSshApplied': False}))

try:
    main()
except RestoreError as error:
    print(str(error) + ' No containers were started.', file=sys.stderr)
    sys.exit(1)
except Exception:
    # Metadata, inspect output and environment values may contain credentials.
    # Do not print exception details or subprocess output into operator logs.
    print('Migration restore refused or incomplete. No containers were started. Preserve the private bundle and inspect the validation procedure before retrying.', file=sys.stderr)
    sys.exit(1)
PY

"""Opt-in release-source consumer against the existing isolated API fixture.

Requires an explicit source commit, toolchain and loopback DynamoDB endpoint.
Reuses installed dependency versions; does not execute a released app binary or
its authentication UI. No installed app, account, project or update policy changes.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from urllib.parse import urljoin
import select


def main():
    repo = Path(__file__).resolve().parents[1]
    source = os.environ['RELEASE_CONTRACT_SOURCE']
    flutter = os.environ['OWNER_NATIVE_FLUTTER']
    node = os.environ['DOWNLOAD_TEST_NODE']
    endpoint = os.environ['CLOUD_UPLOAD_DYNAMODB_ENDPOINT']
    if not endpoint.startswith('http://127.0.0.1:'):
        raise ValueError('Use only an isolated loopback DynamoDB Local endpoint.')
    evidence = Path(tempfile.mkdtemp(prefix='mixroom_release_contract_evidence_'))
    print(f'Release-source contract evidence: {evidence}', flush=True)
    with tempfile.TemporaryDirectory(prefix='mixroom_release_contract_') as temporary:
        root = Path(temporary).resolve()
        (root / 'bundles').mkdir()
        (root / 'tmp').mkdir()
        tree = root / 'source'
        tree.mkdir()
        archive = root / 'source.tar'
        with archive.open('wb') as output:
            subprocess.run(['git', 'archive', source, 'lib', 'pubspec.yaml', 'pubspec.lock'],
                cwd=repo, stdout=output, check=True)
        subprocess.run(['tar', '-xf', str(archive), '-C', str(tree)], check=True)
        config = json.loads((repo / '.dart_tool/package_config.json').read_text())
        for package in config['packages']:
            package['rootUri'] = (tree.as_uri() + '/' if package['name'] == 'mixroom' else
                urljoin((repo / '.dart_tool').as_uri() + '/', package['rootUri']))
        (tree / '.dart_tool').mkdir()
        (tree / '.dart_tool/package_config.json').write_text(json.dumps(config))
        shutil.copy(repo / '.dart_tool/package_graph.json', tree / '.dart_tool')
        shutil.copy(repo / '.flutter-plugins-dependencies', tree)
        (tree / 'test').mkdir()
        shutil.copy(repo / 'test/support/released_cloud_contract_case.dart', tree / 'test/release_contract_test.dart')
        env = {**os.environ, 'OWNER_DOWNLOAD_APP_PUBLICATION': 'true',
            'OWNER_DOWNLOAD_REAL_INVITATIONS': 'true', 'OWNER_DOWNLOAD_LEGACY_COMPATIBILITY': 'true',
            'OWNER_DOWNLOAD_FIXTURE_ROOT': str(root / 'bundles'),
            'PYTHONDONTWRITEBYTECODE': '1', 'AWS_EC2_METADATA_DISABLED': 'true'}
        with (evidence / 'fixture.log').open('w') as fixture_log:
            fixture = subprocess.Popen([node, 'test/app-fixture.js'],
                cwd=repo / 'cloudflare/cloud-project-downloads-worker', env=env,
                stdout=subprocess.PIPE, stderr=fixture_log, text=True)
            try:
                # Synthetic bearer configuration stays in an owned 0600 file.
                if not select.select([fixture.stdout], [], [], 30)[0]:
                    raise TimeoutError('Owned API fixture did not become ready.')
                info = json.loads(fixture.stdout.readline())
                configuration = root / 'fixture.json'
                configuration.write_text(json.dumps({**info, 'workspace': str(root), 'evidence': str(evidence)}))
                configuration.chmod(0o600)
                with (evidence / 'consumer.log').open('w') as output:
                    result = subprocess.run([flutter, 'test', '--no-pub', '--no-test-assets', '--timeout=2m',
                        'test/release_contract_test.dart',
                        '--dart-define=APP_API_BASE_URL=https://api.release.test',
                        '--dart-define=SUBSCRIPTION_API_BASE_URL=https://api.release.test',
                        f'--dart-define=RELEASE_CONTRACT_CONFIG={configuration}'],
                        cwd=tree, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=180)
                service = tree / 'lib/helpers/cloud_project_service.dart'
                provenance = {'source_commit': subprocess.check_output(
                    ['git', 'rev-parse', source], cwd=repo, text=True).strip(),
                    'service_sha256': hashlib.sha256(service.read_bytes()).hexdigest(),
                    'source_pubspec_version': next(line for line in (tree / 'pubspec.yaml').read_text().splitlines() if line.startswith('version:')),
                    'dependency_versions': 'current installed package configuration',
                    'authentication': 'fixture session bearer, validated by production backend; login UI untested',
                    'released_binary_execution': False, 'consumer_exit': result.returncode}
                (evidence / 'result.json').write_text(json.dumps(provenance, indent=2))
                return result.returncode
            finally:
                fixture.terminate()
                try:
                    fixture.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    fixture.kill()
                    fixture.wait()


if __name__ == '__main__':
    raise SystemExit(main())

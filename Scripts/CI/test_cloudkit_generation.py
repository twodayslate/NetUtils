import copy
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

import cloudkit_schema as schema

SPEC = importlib.util.spec_from_file_location("deploy_cloudkit", Path(__file__).with_name("deploy-cloudkit-schema.py"))
DEPLOY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(DEPLOY)


class GenerationTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        (self.root / 'ec3730.xcodeproj').mkdir()
        self.project = {"files": []}
        self.add_model('First', '<entity name="Item"><attribute name="title" optional="YES" attributeType="String"/></entity>')

    def add_model(self, name, content):
        path = self.root / 'ec3730' / (name + '.xcdatamodeld') / 'Current.xcdatamodel' / 'contents'
        path.parent.mkdir(parents=True)
        path.write_text('<model>' + content + '</model>')
        self.project['files'].append({"path": 'ec3730/' + name + '.xcdatamodeld',
                                      "current-version": "Current.xcdatamodel",
                                      "target-membership": ["ec3730/compile-sources"]})
        (self.root / 'ec3730.xcodeproj/project.xcproj').write_text(json.dumps(self.project))
        return path

    def test_every_current_model_and_asset_companion_is_generated(self):
        self.add_model('Second', '<entity name="Other"><attribute name="data" optional="YES" attributeType="Binary"/></entity>')
        contract = schema.core_data_contract(self.root)
        self.assertEqual(contract['models'], {'First': ['Item'], 'Second': ['Other']})
        self.assertEqual(contract['recordTypes']['CD_Item'], {
            'CD_entityName': 'STRING', 'CD_title': 'STRING', 'CD_title_ckAsset': 'ASSET'})
        self.assertEqual(contract['recordTypes']['CD_Other']['CD_data_ckAsset'], 'ASSET')

    def test_unregistered_model_cannot_silently_escape_generation(self):
        self.add_model('Second', '<entity name="Other"/>')
        self.project['files'].pop()
        (self.root / 'ec3730.xcodeproj/project.xcproj').write_text(json.dumps(self.project))
        with self.assertRaisesRegex(ValueError, 'Every app Core Data model'):
            schema.core_data_contract(self.root)

    def test_only_xcode_current_version_is_used(self):
        old = self.root / 'ec3730/First.xcdatamodeld/Old.xcdatamodel/contents'
        old.parent.mkdir()
        old.write_text('<model><entity name="Retired"/></model>')
        self.assertEqual(schema.core_data_contract(self.root)['models'], {'First': ['Item']})

    def test_all_supported_primitive_mappings(self):
        attributes = ''.join(f'<attribute name="field{i}" optional="YES" attributeType="{kind}"/>'
                             for i, kind in enumerate(schema.ATTRIBUTE_TYPES))
        self.add_model('Numbers', '<entity name="Values">' + attributes + '</entity>')
        fields = schema.core_data_contract(self.root)['recordTypes']['CD_Values']
        for i, (kind, value) in enumerate(schema.ATTRIBUTE_TYPES.items()):
            self.assertEqual(fields[f'CD_field{i}'], value)
            self.assertEqual(f'CD_field{i}_ckAsset' in fields, kind in {'String', 'Binary'})

    def test_one_to_many_stores_only_to_one_foreign_key(self):
        self.add_model('Relationships', '''
          <entity name="Parent"><relationship name="children" optional="YES" toMany="YES" destinationEntity="Child" inverseName="parent"/></entity>
          <entity name="Child"><relationship name="parent" optional="YES" maxCount="1" destinationEntity="Parent" inverseName="children"/></entity>
        ''')
        records = schema.core_data_contract(self.root)['recordTypes']
        self.assertEqual(records['CD_Parent'], {'CD_entityName': 'STRING'})
        self.assertEqual(records['CD_Child']['CD_parent'], 'STRING')

    def test_unknown_or_unsupported_model_constructs_stop_generation(self):
        cases = [
            '<entity name="A" parentEntity="B"/>',
            '<entity name="A" renamingIdentifier="B"/>',
            '<entity name="A"><attribute name="value" attributeType="Transformable" optional="YES"/></entity>',
            '<entity name="A"><attribute name="value" attributeType="Decimal" optional="YES"/></entity>',
            '<entity name="A"><attribute name="value" attributeType="String"/></entity>',
            '<entity name="A"><attribute name="value" attributeType="String" optional="YES" allowsCloudEncryption="YES"/></entity>',
            '<entity name="A"><attribute name="value" attributeType="String" optional="YES" derived="YES"/></entity>',
            '<entity name="A"><attribute name="value" attributeType="String" optional="YES" derivationExpression="uppercase:(title)"/></entity>',
            '<entity name="A"><relationship name="parent" optional="YES" destinationEntity="Missing" inverseName="child"/></entity>',
            '<entity name="A"><unknown/></entity>',
            '<entity name="A"/><configuration name="Private"/>',
            '<entity name="A"><attribute name="value" attributeType="String" optional="YES"/><attribute name="value_ckAsset" attributeType="String" optional="YES"/></entity>',
            '''<entity name="A"><relationship name="bs" optional="YES" toMany="YES" destinationEntity="B" inverseName="as"/></entity>
               <entity name="B"><relationship name="as" optional="YES" toMany="YES" destinationEntity="A" inverseName="bs"/></entity>''',
        ]
        path = self.root / 'ec3730/First.xcdatamodeld/Current.xcdatamodel/contents'
        for content in cases:
            with self.subTest(content=content), self.assertRaises(ValueError):
                path.write_text('<model>' + content + '</model>')
                schema.core_data_contract(self.root)

    def test_transient_properties_are_not_exported(self):
        path = self.root / 'ec3730/First.xcdatamodeld/Current.xcdatamodel/contents'
        path.write_text('<model><entity name="A"><attribute name="value" transient="YES" attributeType="Undefined"/></entity></model>')
        self.assertEqual(schema.core_data_contract(self.root)['recordTypes']['CD_A'], {'CD_entityName': 'STRING'})

    def test_current_bundled_contract_is_generated_from_models(self):
        self.assertEqual(json.loads(schema.CORE_DATA_PATH.read_text()), schema.core_data_contract())

    def test_baseline_fields_indexes_permissions_and_retired_types_are_preserved(self):
        baseline = schema.parse_schema(schema.BASELINE_PATH.read_text())
        desired = schema.desired_schema()
        self.assertEqual(schema.preservation_problems(baseline, desired), [])
        self.assertEqual(desired['Users'], baseline['Users'])
        for name, record in baseline.items():
            self.assertEqual(record.grants, desired[name].grants)
            for key, value in record.fields.items():
                self.assertEqual(value, desired[name].fields[key])
        with patch.object(schema, 'full_contract', return_value={'recordTypes': {}}):
            self.assertEqual(schema.desired_schema(), baseline)

    def test_existing_field_type_cannot_change(self):
        contract = schema.full_contract()
        contract['recordTypes']['CD_PingItem']['CD_error'] = 'INT64'
        with patch.object(schema, 'full_contract', return_value=contract), self.assertRaisesRegex(ValueError, 'Incompatible field type'):
            schema.desired_schema()

    def test_full_schema_round_trips_and_includes_all_required_fields(self):
        desired = schema.desired_schema()
        self.assertEqual(schema.parse_schema(schema.render_schema(desired)), desired)
        for name, fields in schema.full_contract()['recordTypes'].items():
            for key, kind in fields.items():
                self.assertEqual(desired[name].fields[key].type, kind)

    def test_parser_rejects_unknown_syntax_instead_of_dropping_it(self):
        for text in ['DEFINE SCHEMA garbage', 'DEFINE SCHEMA ROLE custom;',
                     'DEFINE SCHEMA RECORD TYPE A (name STRING FOO);',
                     'DEFINE SCHEMA RECORD TYPE A (name STRING); unexpected']:
            with self.subTest(text=text), self.assertRaises(ValueError):
                schema.parse_schema(text)


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name)
        self.production = schema.parse_schema('DEFINE SCHEMA RECORD TYPE A (old STRING, GRANT WRITE TO "_creator");')
        self.desired = copy.deepcopy(self.production)
        self.desired['A'].fields['new'] = schema.Field('INT64')
        self.development = copy.deepcopy(self.production)
        self.calls = []
        self.mutate = None
        self.patches = [patch.object(DEPLOY, 'desired_schema', return_value=self.desired),
                        patch.object(DEPLOY, 'full_contract', return_value={'teamID': 'TEAM', 'containerID': 'CONTAINER'}),
                        patch.object(DEPLOY, 'run_asc', side_effect=self.asc),
                        patch.dict(os.environ, {'CLOUDKIT_MANAGEMENT_TOKEN': 'test-secret', 'ASC_WEB_SESSION': 'test-session'}, clear=True)]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def asc(self, args, directory, label):
        self.calls.append(args[:3])
        if self.mutate:
            self.mutate(args)
        if args[:3] == ['cloudkit', 'schema', 'export']:
            environment = args[args.index('--environment') + 1]
            value = self.production if environment == 'production' else self.development
            Path(args[args.index('--out') + 1]).write_text(schema.render_schema(value))
        elif args[:3] == ['cloudkit', 'schema', 'import']:
            self.assertNotIn('--allow-deletions', args)
            self.development = copy.deepcopy(self.desired)
        elif args[:3] == ['cloudkit', 'schema', 'deploy']:
            self.assertIn('--fail-on-breaking', args)
            self.assertIn('--confirm', args)
            self.production = copy.deepcopy(self.development)

    def run_deploy(self, apply=True):
        with redirect_stdout(io.StringIO()):
            DEPLOY.deploy(self.path, apply)

    def assert_no_writes(self):
        self.assertNotIn(['cloudkit', 'schema', 'import'], self.calls)
        self.assertNotIn(['cloudkit', 'schema', 'deploy'], self.calls)

    def test_validated_additions_import_then_deploy_and_verify(self):
        self.run_deploy()
        self.assertEqual(self.production, self.desired)
        self.assertEqual(self.development, self.desired)
        self.assertLess(self.calls.index(['cloudkit', 'schema', 'import']), self.calls.index(['cloudkit', 'schema', 'deploy']))

    def test_no_change_does_not_require_web_session_or_deploy(self):
        self.production = copy.deepcopy(self.desired)
        self.development = copy.deepcopy(self.desired)
        os.environ.pop('ASC_WEB_SESSION')
        self.run_deploy()
        self.assert_no_writes()
        self.assertNotIn(['web', 'auth', 'import'], self.calls)

    def test_dry_run_does_not_import_session_or_mutate_cloudkit(self):
        os.environ.pop('ASC_WEB_SESSION')
        self.run_deploy(False)
        self.assert_no_writes()
        self.assertNotIn(['web', 'auth', 'import'], self.calls)

    def test_missing_credentials_fail_before_any_write(self):
        os.environ.pop('ASC_WEB_SESSION')
        with self.assertRaisesRegex(ValueError, 'Missing ASC_WEB_SESSION'):
            self.run_deploy()
        self.assert_no_writes()
        os.environ.pop('CLOUDKIT_MANAGEMENT_TOKEN')
        with self.assertRaisesRegex(ValueError, 'Missing CLOUDKIT_MANAGEMENT_TOKEN'):
            self.run_deploy()

    def test_apple_validation_or_session_failure_stops_before_writes(self):
        for command in [['cloudkit', 'schema', 'validate'], ['web', 'auth', 'import'],
                        ['cloudkit', 'console', 'status']]:
            with self.subTest(command=command):
                self.calls = []
                def fail(args):
                    if args[:3] == command:
                        raise ValueError('Apple rejected the request')
                self.mutate = fail
                with self.assertRaisesRegex(ValueError, 'Apple rejected'):
                    self.run_deploy()
                self.assert_no_writes()

    def test_uncertain_deployment_is_not_retried(self):
        def fail(args):
            if args[:3] == ['cloudkit', 'schema', 'deploy']:
                # Model a successful server deployment whose response was lost.
                self.production = copy.deepcopy(self.development)
                raise ValueError('Deployment response lost')
        self.mutate = fail
        with self.assertRaisesRegex(ValueError, 'response lost'):
            self.run_deploy()
        self.assertEqual(self.calls.count(['cloudkit', 'schema', 'deploy']), 1)
        self.mutate = None
        self.calls = []
        self.run_deploy()
        self.assert_no_writes()

    def test_incomplete_production_deployment_cannot_report_success(self):
        def mutate(args):
            if args[:3] == ['cloudkit', 'schema', 'export'] and ['cloudkit', 'schema', 'deploy'] in self.calls:
                self.production['A'].fields.pop('new', None)
        self.mutate = mutate
        with self.assertRaisesRegex(ValueError, 'Production changed or differs'):
            self.run_deploy()

    def test_unplanned_development_fields_are_never_silently_promoted(self):
        self.development['A'].fields['unrelated'] = schema.Field('STRING')
        with self.assertRaisesRegex(ValueError, 'Unplanned field'):
            self.run_deploy()
        self.assert_no_writes()

    def test_production_drift_is_never_silently_overwritten(self):
        self.production['Unexpected'] = copy.deepcopy(self.production['A'])
        with self.assertRaisesRegex(ValueError, 'Unplanned record type'):
            self.run_deploy()
        self.assert_no_writes()

    def test_permission_index_and_type_drift_stop_before_writes(self):
        original = copy.deepcopy(self.development)
        for mutate in [lambda r: r.grants.add(('READ', '_world')),
                       lambda r: r.fields.update(old=schema.Field('STRING', frozenset({'QUERYABLE'}))),
                       lambda r: r.fields.update(old=schema.Field('INT64'))]:
            self.development = copy.deepcopy(original)
            mutate(self.development['A'])
            with self.assertRaises(ValueError):
                self.run_deploy()
            self.assert_no_writes()

    def test_concurrent_development_edit_stops_before_import(self):
        exports = 0
        def mutate(args):
            nonlocal exports
            if args[:3] == ['cloudkit', 'schema', 'export'] and 'development' in args:
                exports += 1
                if exports == 2:
                    self.development['A'].fields['concurrent'] = schema.Field('STRING')
        self.mutate = mutate
        with self.assertRaisesRegex(ValueError, 'changed or differs'):
            self.run_deploy()
        self.assert_no_writes()

    def test_server_mismatch_after_import_stops_before_deploy(self):
        def mutate(args):
            if args[:3] == ['cloudkit', 'schema', 'export'] and ['cloudkit', 'schema', 'import'] in self.calls:
                self.development['A'].fields['serverChanged'] = schema.Field('STRING')
        self.mutate = mutate
        with self.assertRaisesRegex(ValueError, 'changed or differs'):
            self.run_deploy()
        self.assertNotIn(['cloudkit', 'schema', 'deploy'], self.calls)

    def test_failed_tool_output_does_not_expose_credentials(self):
        # Call the original function, outside the orchestration fake.
        self.patches[2].stop()
        failure = subprocess.CalledProcessError(1, ['asc'], stderr='test-secret test-session')
        with patch.object(DEPLOY.subprocess, 'run', side_effect=failure):
            with self.assertRaises(ValueError) as result:
                DEPLOY.run_asc(['web', 'auth', 'import', '--from-env'], self.path, 'Session import')
        self.assertNotIn('test-secret', str(result.exception))
        self.assertNotIn('test-session', str(result.exception))


if __name__ == '__main__':
    unittest.main()

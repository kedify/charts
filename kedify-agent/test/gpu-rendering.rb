#!/usr/bin/env ruby
# Run after helm dependency build. Uses Ruby's standard library.
require 'fileutils'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

CHART = File.expand_path('..', __dir__)

def render(*settings, failure: nil, chart: CHART, string: nil)
  args = ['helm', 'template', 'insights-step6', chart, '--namespace', 'insights-step6-gpu',
          '--set', 'agent.createApiKeySecret=false']
  settings.each { |value| args.concat(['--set', value]) }
  args.concat(['--set-string', string]) if string
  out, err, status = Open3.capture3(*args)
  if failure
    raise "expected #{failure}: #{err}" if status.success? || !err.include?(failure)
    return
  end
  raise err unless status.success?
  YAML.load_stream(out).compact
end

def exporter(docs, kind)
  docs.select { |doc| doc['kind'] == kind && doc.dig('metadata', 'labels', 'helm.sh/chart') == 'dcgm-exporter-4.9.0' }
end

def gpu_address(docs, env_name = 'INSIGHTS_GPU_DCGM_SERVICE')
  agent = docs.find { |doc| doc['kind'] == 'Deployment' && doc.dig('spec', 'template', 'spec', 'serviceAccountName') == 'kedify-agent' }
  agent.fetch('spec').fetch('template').fetch('spec').fetch('containers').flat_map { |c| c.fetch('env', []) }
       .select { |v| v['name'] == env_name }.map { |v| v['value'] }
end

existing = 'agent.insights.gpu.existingService=gpu-operator/existing:9400'
install = 'agent.insights.gpu.installExporter=true'
role = 'agent.insights.gpu.createDiscoveryRole=true'
off = render
reuse = render(existing)
raise 'unexpected exporter' unless [off, reuse].all? { |docs| exporter(docs, 'DaemonSet').empty? && exporter(docs, 'Service').empty? }
raise 'unexpected GPU environment' unless gpu_address(off).empty? && gpu_address(reuse) == ['gpu-operator/existing:9400']
raise 'reuse must preserve resource count' unless off.size == reuse.size

federation_env = 'INSIGHTS_RUNTIME_PROMETHEUS_SERVICE'
federation = 'agent.insights.prometheusService=monitoring/prometheus:9090'
prom = render(federation)
raise 'federation enabled by default' unless gpu_address(off, federation_env).empty?
raise 'wrong federation endpoint' unless gpu_address(prom, federation_env) == ['monitoring/prometheus:9090']
rbac = ->(docs) { docs.select { |doc| %w[Role ClusterRole RoleBinding ClusterRoleBinding].include?(doc['kind']) } }
raise 'federation changed chart resources or permissions' unless prom.size == off.size && rbac.call(prom) == rbac.call(off)
combined = render(federation, existing)
raise 'lost direct GPU service' unless gpu_address(combined) == gpu_address(reuse) && gpu_address(combined, federation_env) == gpu_address(prom, federation_env)
['https://external.example:9090', 'monitoring/1invalid:80', 'bad_/prom:9090', 'monitoring/prom:0',
 'monitoring/prom:65536', 'monitoring/prom:9090/federate', "#{'a' * 64}/prom:80", 'true', '123'].each do |bad|
  render("agent.insights.prometheusService=#{bad}", failure: 'agent.insights.prometheusService')
end

agent_subject = {'kind' => 'ServiceAccount', 'name' => 'kedify-agent', 'namespace' => 'insights-step6-gpu'}
bound_roles = off.select { |doc| doc['kind'] == 'ClusterRoleBinding' && doc.fetch('subjects', []).include?(agent_subject) }
                 .map { |binding| binding.dig('roleRef', 'name') }
agent_rules = off.select { |doc| doc['kind'] == 'ClusterRole' && bound_roles.include?(doc.dig('metadata', 'name')) }
                 .flat_map { |role_doc| role_doc.fetch('rules') }
[['', 'services', 'get'], ['discovery.k8s.io', 'endpointslices', 'list'], ['', 'pods', 'get']].each do |group, resource, verb|
  granted = agent_rules.any? do |rule|
    rule['apiGroups'].include?(group) && rule['resources'].include?(resource) && rule['verbs'].include?(verb) && !rule['resourceNames']
  end
  raise "default Agent RBAC missing #{verb} #{resource}" unless granted
end

# Earlier draft values must never install an exporter. A missing Insights group
# still renders the existing Agent, including the CPU compatibility path.
['dcgm-exporter.enabled=true', 'dcgm-exporter=null', 'agent.insights=null', 'agent.insights.gpu=null', 'tags.gpuExporter=true'].each do |setting|
  docs = render(setting)
  raise "unexpected GPU installation with #{setting}" unless exporter(docs, 'DaemonSet').empty? && gpu_address(docs).empty?
end
render(string: 'agent.insights.gpu.installExporter=false', failure: 'must be a boolean')
render(install, 'dcgm-exporter=null', failure: 'missing Kedify GPU exporter defaults')
render('agent.insights=null', 'tags.gpuExporter=true', failure: 'requires agent.insights.gpu.installExporter=true')
# Helm --reuse-values uses the *previous chart's* values as parent defaults,
# unlike a normal -f override. Model the pre-GPU release with its CPU settings.
Dir.mktmpdir('insights-step6-helm-upgrade') do |dir|
  chart = File.join(dir, 'kedify-agent')
  FileUtils.cp_r(CHART, chart)
  path = File.join(chart, 'values.yaml')
  prior = YAML.load_stream(File.read(path)).first
  prior.fetch('agent').fetch('insights').delete('prometheusService')
  prior.fetch('agent').fetch('insights').delete('gpu')
  prior.delete('dcgm-exporter')
  prior.delete('tags')
  File.write(path, JSON.pretty_generate(prior))
  render(chart: chart, failure: '--set agent.insights.gpu.installExporter=false')
  render(install, chart: chart, failure: 'missing Kedify GPU exporter defaults')
  render(install, 'tags.gpuExporter=false', chart: chart, failure: 'missing Kedify GPU exporter defaults')
  legacy_off = render('agent.insights.gpu.installExporter=false', chart: chart)
  raise 'legacy explicit opt-out installed exporter' unless exporter(legacy_off, 'DaemonSet').empty? && gpu_address(legacy_off).empty?
  raise 'legacy values enabled federation' unless gpu_address(legacy_off, federation_env).empty?
  legacy_prom = render('agent.insights.gpu.installExporter=false', federation, chart: chart)
  raise 'legacy values lost federation' unless gpu_address(legacy_prom, federation_env) == gpu_address(prom, federation_env)

end
render('agent.insights.gpu.installExporter=invalid', failure: 'must be a boolean')
installed = render(install, 'dcgm-exporter.enabled=false')
raise 'expected one exporter' unless exporter(installed, 'DaemonSet').size == 1 && exporter(installed, 'Service').size == 1
raise 'unexpected ServiceMonitor' unless exporter(installed, 'ServiceMonitor').empty?
raise 'wrong default exporter' unless gpu_address(installed) == ['insights-step6-gpu/insights-step6-dcgm-exporter:9400']
pod = exporter(installed, 'DaemonSet').first.dig('spec', 'template', 'spec')
raise 'exporter needs its own pod IP' if pod['hostNetwork']
raise 'Linux nodes only' unless pod['nodeSelector'] == {'kubernetes.io/os' => 'linux'}
terms = pod.dig('affinity', 'nodeAffinity', 'requiredDuringSchedulingIgnoredDuringExecution', 'nodeSelectorTerms')
excluded = %w[nvidia.com/gpu.deploy.dcgm-exporter nvidia.com/gpu.deploy.dcgm-exporter-dra]
guards = excluded.map { |key| {'key' => key, 'operator' => 'NotIn', 'values' => ['true']} }
gpu_labels = {'nvidia.com/gpu.present' => 'true', 'kubernetes.azure.com/accelerator' => 'nvidia', 'cloud.google.com/gke-gpu' => 'true'}
expected_terms = gpu_labels.map do |key, value|
  {'matchExpressions' => [{'key' => key, 'operator' => 'In', 'values' => [value]}] + guards}
end
raise 'each scheduling path needs a GPU and both Operator exclusions' unless terms == expected_terms
raise 'GPU taints' unless pod['tolerations'].include?({'key' => 'nvidia.com/gpu', 'operator' => 'Exists'})
raise 'unnecessary capabilities' unless Array(pod['containers'].first.dig('securityContext', 'capabilities', 'add')).empty?
env = pod.fetch('containers').first.fetch('env')
%w[NVIDIA_MIG_MONITOR_DEVICES NVIDIA_MIG_CONFIG_DEVICES].each do |name|
  raise "unexpected MIG device access: #{name}" unless env.select { |v| v['name'] == name } == [{'name' => name, 'value' => ''}]
end
custom_env = render(install, 'dcgm-exporter.extraEnv[0].name=NVIDIA_MIG_MONITOR_DEVICES', 'dcgm-exporter.extraEnv[0].value=',
                    'dcgm-exporter.extraEnv[1].name=NVIDIA_MIG_CONFIG_DEVICES', 'dcgm-exporter.extraEnv[1].value=',
                    'dcgm-exporter.extraEnv[2].name=TZ', 'dcgm-exporter.extraEnv[2].value=UTC')
custom_pod_env = exporter(custom_env, 'DaemonSet').first.dig('spec', 'template', 'spec', 'containers').first.fetch('env')
{'NVIDIA_MIG_MONITOR_DEVICES' => '', 'NVIDIA_MIG_CONFIG_DEVICES' => '', 'TZ' => 'UTC'}.each do |name, value|
  raise "unexpected custom exporter env: #{name}" unless custom_pod_env.select { |v| v['name'] == name } == [{'name' => name, 'value' => value}]
end
configs = exporter(installed, 'ConfigMap').map { |cm| cm.fetch('data') }.reduce({}, :merge)
raise 'missing pod UID' unless YAML.load_stream(configs.fetch('config.yaml')).first.dig('sources', 'kubernetes', 'pod_uid') == true
raise 'unexpected counters' unless configs.fetch('metrics').strip.lines.map { |s| s.split(',').first }.sort == %w[DCGM_FI_DEV_FB_CAPACITY_BYTES DCGM_FI_DEV_FB_USED_BYTES DCGM_FI_DEV_GPU_UTIL_RATIO]
raise 'excess exporter RBAC' unless exporter(installed, 'ClusterRole').first.fetch('rules') == [{'apiGroups' => [''], 'resources' => ['pods'], 'verbs' => %w[get list watch]}]

custom = render(install, 'dcgm-exporter.fullnameOverride=gpu-observer', 'dcgm-exporter.namespaceOverride=gpu-system', 'dcgm-exporter.service.port=9500', 'dcgm-exporter.config.outputs.prometheus.listen=:9500')
service = exporter(custom, 'Service').first
raise 'mismatched exporter address' unless gpu_address(custom) == ["#{service.dig('metadata', 'namespace')}/#{service.dig('metadata', 'name')}:#{service.dig('spec', 'ports').first.fetch('port')}"]
restricted = 'agent.rbac.ingressAutoWire=false'
disabled = render(existing, restricted, string: 'agent.insights.gpu.createDiscoveryRole=false')
raise 'quoted opt-out granted discovery' unless rbac.call(disabled) == rbac.call(render(restricted))
render(existing, role, string: 'agent.rbac.readServices=false', failure: 'Role requires')
scoped = render('agent.insights.gpu.existingService=null/existing:9400', role, restricted)
access = scoped.find { |d| d['kind'] == 'Role' && d.dig('metadata', 'namespace') == 'null' }
expected = [{'apiGroups' => [''], 'resources' => ['services'], 'resourceNames' => ['existing'], 'verbs' => ['get']},
            {'apiGroups' => ['discovery.k8s.io'], 'resources' => ['endpointslices'], 'verbs' => ['list']},
            {'apiGroups' => [''], 'resources' => ['pods'], 'verbs' => ['get']}]
raise 'unexpected discovery permissions' unless access.fetch('rules') == expected
binding = scoped.find { |d| d['kind'] == 'RoleBinding' && d.dig('metadata', 'name') == access.dig('metadata', 'name') }
raise 'wrong discovery binding' unless binding.dig('metadata', 'namespace') == 'null' && binding.fetch('subjects') == [{'kind' => 'ServiceAccount', 'name' => 'kedify-agent', 'namespace' => 'insights-step6-gpu'}]
raise 'numeric namespace prefix' unless gpu_address(render('agent.insights.gpu.existingService=1ns/valid:80')) == ['1ns/valid:80']
render('agent.insights.gpu.existingService=valid/1bad:80', failure: 'namespace/service:port')
render(existing, install, failure: 'choose either')
render(install, 'dcgm-exporter.service.enable=false', failure: 'service.enable')
render('agent.insights.gpu.existingService=https://host', failure: 'namespace/service:port')
render('agent.insights.gpu.existingService=ns/service:65536', failure: '65535')
render(role, failure: 'trusted exporter Service')
%w[create readServices readPods].each { |key| render(existing, role, "agent.rbac.#{key}=false", failure: 'Role requires') }
amd = 'agent.insights.gpu.amdExistingService=amd-gpu/exporter:5000'
amd_env = 'INSIGHTS_GPU_AMD_SERVICE'
amd_only = render(amd)
raise 'unexpected AMD defaults' unless gpu_address(off, amd_env).empty? && amd_only.size == off.size
raise 'unexpected NVIDIA collection' unless gpu_address(amd_only).empty? && exporter(amd_only, 'DaemonSet').empty?
raise 'missing AMD configuration' unless gpu_address(amd_only, amd_env) == ['amd-gpu/exporter:5000']
[existing, install].each do |nvidia|
  both = render(nvidia, amd, role)
  raise 'missing NVIDIA configuration' unless gpu_address(both).size == 1
  raise 'missing AMD configuration' unless gpu_address(both, amd_env) == ['amd-gpu/exporter:5000']
  amd_role = both.find { |d| d['kind'] == 'Role' && d.dig('metadata', 'name') == 'insights-step6-amd-gpu-discovery' }
  raise 'wrong AMD Role scope' unless amd_role.dig('metadata', 'namespace') == 'amd-gpu'
  raise 'wrong AMD discovery rights' unless amd_role.fetch('rules') == [expected.first.merge('resourceNames' => ['exporter'])] + expected.drop(1)
  amd_binding = both.find { |d| d['kind'] == 'RoleBinding' && d.dig('metadata', 'namespace') == 'amd-gpu' }
  raise 'wrong AMD Role binding' unless amd_binding.fetch('subjects') == [agent_subject] && amd_binding.dig('roleRef', 'name') == amd_role.dig('metadata', 'name')
end
render(amd, 'agent.insights.gpu.existingService=amd-gpu/exporter:5000', failure: 'endpoints must be distinct')
render(install, 'agent.insights.gpu.amdExistingService=insights-step6-gpu/insights-step6-dcgm-exporter:9400', failure: 'endpoints must be distinct')
render('agent.insights.gpu.amdExistingService=amd-gpu/1bad:80', failure: 'namespace/service:port')
puts 'GPU chart rendering passed'

#!/usr/bin/env ruby
# Run after helm dependency build. Uses Ruby's standard library.
require 'open3'
require 'yaml'

CHART = File.expand_path('..', __dir__)

def render(*settings, failure: nil)
  args = ['helm', 'template', 'insights-step6', CHART, '--namespace', 'insights-step6-gpu',
          '--set', 'agent.createApiKeySecret=false']
  settings.each { |value| args.concat(['--set', value]) }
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

def gpu_address(docs)
  agent = docs.find { |doc| doc['kind'] == 'Deployment' && doc.dig('spec', 'template', 'spec', 'serviceAccountName') == 'kedify-agent' }
  agent.fetch('spec').fetch('template').fetch('spec').fetch('containers').flat_map { |c| c.fetch('env', []) }
       .select { |v| v['name'] == 'INSIGHTS_GPU_DCGM_SERVICE' }.map { |v| v['value'] }
end

existing = 'agent.insights.gpu.existingService=gpu-operator/existing:9400'
install = 'dcgm-exporter.enabled=true'
role = 'agent.insights.gpu.createDiscoveryRole=true'
off = render
reuse = render(existing)
raise 'unexpected exporter' unless [off, reuse].all? { |docs| exporter(docs, 'DaemonSet').empty? && exporter(docs, 'Service').empty? }
raise 'unexpected GPU environment' unless gpu_address(off).empty? && gpu_address(reuse) == ['gpu-operator/existing:9400']
raise 'reuse must preserve resource count' unless off.size == reuse.size

installed = render(install)
raise 'expected one exporter' unless exporter(installed, 'DaemonSet').size == 1 && exporter(installed, 'Service').size == 1
raise 'unexpected ServiceMonitor' unless exporter(installed, 'ServiceMonitor').empty?
raise 'wrong default exporter' unless gpu_address(installed) == ['insights-step6-gpu/insights-step6-dcgm-exporter:9400']
pod = exporter(installed, 'DaemonSet').first.dig('spec', 'template', 'spec')
raise 'exporter needs its own pod IP' if pod['hostNetwork']
raise 'GPU nodes only' unless pod['nodeSelector'] == {'nvidia.com/gpu.present' => 'true'}
terms = pod.dig('affinity', 'nodeAffinity', 'requiredDuringSchedulingIgnoredDuringExecution', 'nodeSelectorTerms')
excluded = %w[nvidia.com/gpu.deploy.dcgm-exporter nvidia.com/gpu.deploy.dcgm-exporter-dra]
raise 'GPU Operator exporter node exclusion' unless terms == [{'matchExpressions' => excluded.map { |key| {'key' => key, 'operator' => 'NotIn', 'values' => ['true']} }}]
raise 'GPU taints' unless pod['tolerations'].include?({'key' => 'nvidia.com/gpu', 'operator' => 'Exists'})
raise 'unnecessary capabilities' unless Array(pod['containers'].first.dig('securityContext', 'capabilities', 'add')).empty?
configs = exporter(installed, 'ConfigMap').map { |cm| cm.fetch('data') }.reduce({}, :merge)
raise 'missing pod UID' unless YAML.load_stream(configs.fetch('config.yaml')).first.dig('sources', 'kubernetes', 'pod_uid') == true
raise 'unexpected counters' unless configs.fetch('metrics').strip.lines.map { |s| s.split(',').first }.sort == %w[DCGM_FI_DEV_FB_CAPACITY_BYTES DCGM_FI_DEV_FB_USED_BYTES DCGM_FI_DEV_GPU_UTIL_RATIO]
raise 'excess exporter RBAC' unless exporter(installed, 'ClusterRole').first.fetch('rules') == [{'apiGroups' => [''], 'resources' => ['pods'], 'verbs' => %w[get list watch]}]

custom = render(install, 'dcgm-exporter.fullnameOverride=gpu-observer', 'dcgm-exporter.namespaceOverride=gpu-system', 'dcgm-exporter.service.port=9500', 'dcgm-exporter.config.outputs.prometheus.listen=:9500')
service = exporter(custom, 'Service').first
raise 'mismatched exporter address' unless gpu_address(custom) == ["#{service.dig('metadata', 'namespace')}/#{service.dig('metadata', 'name')}:#{service.dig('spec', 'ports').first.fetch('port')}"]
scoped = render(existing, role, 'agent.rbac.ingressAutoWire=false')
access = scoped.find { |d| d['kind'] == 'Role' && d.dig('metadata', 'namespace') == 'gpu-operator' }
expected = [{'apiGroups' => [''], 'resources' => ['services'], 'resourceNames' => ['existing'], 'verbs' => ['get']},
            {'apiGroups' => ['discovery.k8s.io'], 'resources' => ['endpointslices'], 'verbs' => ['list']},
            {'apiGroups' => [''], 'resources' => ['pods'], 'verbs' => ['get']}]
raise 'unexpected discovery permissions' unless access.fetch('rules') == expected
binding = scoped.find { |d| d['kind'] == 'RoleBinding' && d.dig('metadata', 'name') == access.dig('metadata', 'name') }
raise 'wrong discovery binding' unless binding.dig('metadata', 'namespace') == 'gpu-operator' && binding.fetch('subjects') == [{'kind' => 'ServiceAccount', 'name' => 'kedify-agent', 'namespace' => 'insights-step6-gpu'}]
render(existing, install, failure: 'choose either')
render(install, 'dcgm-exporter.service.enable=false', failure: 'service.enable')
render('agent.insights.gpu.existingService=https://host', failure: 'namespace/service:port')
render('agent.insights.gpu.existingService=ns/service:65536', failure: '65535')
render(role, failure: 'trusted exporter Service')
%w[create readServices readPods].each { |key| render(existing, role, "agent.rbac.#{key}=false", failure: 'Role requires') }
puts 'GPU chart rendering passed'

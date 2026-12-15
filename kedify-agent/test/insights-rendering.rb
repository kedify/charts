# Run after helm dependency build. Uses Ruby's standard library.
require 'open3'
require 'yaml'

CHART = File.expand_path('..', __dir__)
AGENT = {'kind' => 'ServiceAccount', 'name' => 'kedify-agent', 'namespace' => 'release'}

def render(*settings, failure: nil, string: nil, json: nil, upgrade: false)
  args = ['helm', 'template', 'test', CHART, '-n', 'release', '--set', 'agent.createApiKeySecret=false']
  args << '--is-upgrade' if upgrade
  settings.each { |value| args.concat(['--set', value]) }
  args.concat(['--set-string', string]) if string
  args.concat(['--set-json', json]) if json
  out, err, status = Open3.capture3(*args)
  if failure
    raise "expected #{failure}: #{err}" if status.success? || !err.include?(failure)
    return
  end
  raise err unless status.success?
  YAML.load_stream(out).compact
end

def env(docs, name)
  agent = docs.find { |d| d['kind'] == 'Deployment' && d.dig('spec', 'template', 'spec', 'serviceAccountName') == AGENT['name'] }
  vars = agent.dig('spec', 'template', 'spec', 'containers').flat_map { |c| c.fetch('env', []) }
  vars.select { |v| v['name'] == name }.map { |v| v['value'] }
end

def exporter(docs, kind)
  docs.select { |d| d['kind'] == kind && d.dig('metadata', 'labels', 'helm.sh/chart').to_s.start_with?('dcgm-exporter-') }
end

def rbac(docs)
  docs.select { |d| %w[Role ClusterRole RoleBinding ClusterRoleBinding].include?(d['kind']) }
end

# Check both the rule and everyone who receives it, including on upgrade.
def check_insights(docs, enabled: nil, batch: enabled, scope: nil)
  raise 'Insights flag' unless env(docs, 'INSIGHTS_ENABLED') == (enabled.nil? ? [] : [enabled.to_s])
  raise 'batch override' unless env(docs, 'METRICS_BATCH_INSIGHTS_ENABLED') == (enabled && !batch ? ['false'] : [])
  raise 'unexpected exporter' unless exporter(docs, 'DaemonSet').empty?
  grants = docs.flat_map do |doc|
    doc.fetch('rules', []).map do |rule|
      next if (Array(rule['apiGroups']) & ['batch', '*']).empty?
      next if (Array(rule['resources']) & ['cronjobs', '*']).empty?
      [doc['kind'], doc.dig('metadata', 'name'), rule]
    end.compact
  end
  role = scope == :fixed ? 'can-read-metrics' : 'kedify-manager-role'
  rule = {'apiGroups' => ['batch'], 'resources' => ['cronjobs'], 'verbs' => ['get']}
  raise "unexpected CronJob grants: #{grants}" unless grants == (scope ? [['ClusterRole', role, rule]] : [])
  return unless scope
  bindings = docs.select { |d| d.dig('roleRef', 'kind') == 'ClusterRole' && d.dig('roleRef', 'name') == role }
  namespaces = bindings.map do |b|
    raise "unexpected subjects for #{role}" unless b['subjects'] == [AGENT]
    b['kind'] == 'ClusterRoleBinding' ? '*' : b.dig('metadata', 'namespace')
  end
  raise "unexpected CronJob scope: #{namespaces}" unless namespaces.sort == (scope == :fixed ? %w[null one release] : ['*'])
end

on = 'agent.insights.enabled=true'
fixed = %w[agent.features.recommendationsForLabeledNamespaces=false global.features.recommendationsForLabeledNamespaces=false]
selected = 'agent.metricsWatchNamespace=one\,null'
off = render
check_insights(off)
cleared = 'agent.metricsWatchNamespace=null'
raise 'cleared CSV changed permissions' unless rbac(render(cleared, upgrade: true)) == rbac(render(upgrade: true))
check_insights(render(on, cleared, upgrade: true), enabled: true, scope: :cluster)
check_insights(render('agent.insights=null', upgrade: true))
disabled = 'agent.insights.enabled=false'
legacy_disabled = render(disabled, *fixed, selected, 'agent.rbac.create=false', upgrade: true)
raise 'legacy label opt-out lost' unless env(legacy_disabled, 'METRICS_FOR_LABELED_NAMESPACES_ENABLED') == ['false']
check_insights(render('agent.insights.enabled=null', upgrade: true))
check_insights(render('agent.kedifyConfiguration.telemetry.kubernetesResources.disabled=false', disabled), enabled: false)
render(string: disabled, failure: 'agent.insights.enabled')
check_insights(render(on), enabled: true, scope: :cluster)
check_insights(render(on, *fixed), enabled: true, scope: :cluster)
check_insights(render(on, 'agent.rbac.readMetrics=false'), enabled: true, batch: false)
check_insights(render(on, 'agent.rbac.create=false'), enabled: true)
[false, true].each do |upgrade|
  docs = render(on, *fixed, selected, 'agent.kedifyConfiguration.telemetry.kubernetesResources.disabled=false', upgrade: upgrade)
  check_insights(docs, enabled: true, scope: :fixed)
  raise 'label discovery enabled' unless env(docs, 'METRICS_FOR_LABELED_NAMESPACES_ENABLED') == ['false']
  raise 'legacy scope changed' unless env(docs, 'METRICS_USE_WATCH_NAMESPACE_FOR_KEDA').empty?
end
%w[agent global].each do |source|
  check_insights(render(on, *fixed, selected, "#{source}.features.recommendationsForLabeledNamespaces=true"), enabled: true, scope: :cluster)
end
['false', 'one\,', 'one\, two'].each { |v| render(on, *fixed, "agent.metricsWatchNamespace=#{v}", failure: 'batch Insights') }
%w[agent.features.recommendationsForLabeledNamespaces agent.rbac.create].each do |flag|
  render(on, *fixed, selected, string: "#{flag}=false", failure: 'batch Insights')
end
# Label enrollment stays additive unless the user restricts monitoring to the list.
names = 'agent.insights.namespaces[0]=one'
list_only = 'agent.insights.includeLabeledNamespaces=false'
mixed = render(on, names)
check_insights(mixed, enabled: true, scope: :cluster)
raise 'missing explicit namespace' unless env(mixed, 'METRICS_WATCH_NAMESPACE') == ['one']
raise 'label discovery disabled' unless env(mixed, 'METRICS_FOR_LABELED_NAMESPACES_ENABLED').empty?
raise 'missing metrics access for labeled namespaces' unless rbac(mixed) == rbac(render(on))
[nil, true].each do |enabled|
  docs = render(names, list_only, "agent.insights.enabled=#{enabled || 'null'}", string: 'agent.insights.namespaces[1]=null', upgrade: true)
  check_insights(docs, enabled: enabled, scope: enabled ? :fixed : nil)
  raise 'fixed scope' unless env(docs, 'METRICS_USE_WATCH_NAMESPACE_FOR_KEDA') == ['true'] && env(docs, 'METRICS_WATCH_NAMESPACE') == ['one,null']
  raise 'label discovery enabled' unless env(docs, 'METRICS_FOR_LABELED_NAMESPACES_ENABLED') == ['false']
  rules = rbac(docs).flat_map { |d| d.fetch('rules', []) }
  raise 'unexpected namespace writes' if rules.any? { |r| Array(r['resources']).include?('namespaces') && (r['verbs'] & %w[update patch]).any? }
end
render(names, selected, failure: 'agent.metricsWatchNamespace')
render(names, *fixed, failure: 'recommendationsForLabeledNamespaces')
check_insights(render(on, names, *fixed, list_only, string: 'agent.insights.namespaces[1]=null'), enabled: true, scope: :fixed)
render(list_only, failure: 'agent.insights.namespaces')
render(names, string: list_only, failure: 'agent.insights.includeLabeledNamespaces')
render(json: 'agent.insights.namespaces=[]', failure: 'agent.insights.namespaces')
%w[one false {one,} {one,BAD} {one,one}].each { |v| render("agent.insights.namespaces=#{v}", failure: 'agent.insights.namespaces') }

restricted = render(on, 'global.features.podResourceProfilesEnabled=false', 'agent.features.podResourceProfilesEnabled=false')
raise 'unexpected kubelet or resize grant' if rbac(restricted).to_s.match?(%r{nodes/proxy|pods/resize})

dcgm = 'INSIGHTS_GPU_DCGM_SERVICE'
amd = 'INSIGHTS_GPU_AMD_SERVICE'
prom = 'INSIGHTS_RUNTIME_PROMETHEUS_SERVICE'
existing = 'agent.insights.gpu.existingService=gpu-operator/existing:9400'
rocm = 'agent.insights.gpu.amdExistingService=amd-gpu/exporter:5000'
install = 'dcgm-exporter.enabled=true'
role = 'agent.insights.gpu.createDiscoveryRole=true'
stopped = render(disabled, names, existing, rocm, role, 'agent.insights.prometheusService=monitoring/prometheus:9090', upgrade: true)
check_insights(stopped, enabled: false)
raise 'disabled Insights widened access' unless rbac(stopped) == rbac(render(names, list_only, upgrade: true))
[dcgm, amd, prom].each { |key| raise "#{key} still wired" unless env(stopped, key).empty? }
independent = render(disabled, install)
raise 'exporter lifecycle coupled to Insights' unless exporter(independent, 'DaemonSet').size == 1 && env(independent, dcgm).empty?
render(disabled, 'dcgm-exporter.enabled=null', failure: 'dcgm-exporter.enabled')
[dcgm, amd, prom].each { |key| raise "#{key} enabled by default" unless env(off, key).empty? }
reuse = render(existing, rocm, 'agent.insights.prometheusService=monitoring/prometheus:9090')
check_insights(reuse)
raise 'unexpected resources or permissions' unless reuse.size == off.size && rbac(reuse) == rbac(off)
raise 'NVIDIA address' unless env(reuse, dcgm) == ['gpu-operator/existing:9400']
raise 'AMD address' unless env(reuse, amd) == ['amd-gpu/exporter:5000']
raise 'Prometheus address' unless env(reuse, prom) == ['monitoring/prometheus:9090']
%w[https://external.example:9090 ns/1bad:80 bad_/prom:9090 ns/prom:0 ns/prom:65536 ns/prom:9090/federate true 123].each do |bad|
  render("agent.insights.prometheusService=#{bad}", failure: 'agent.insights.prometheusService')
end
render('agent.insights.gpu.amdExistingService=amd-gpu/1bad:80', failure: 'namespace/service:port')
render(rocm, 'agent.insights.gpu.existingService=amd-gpu/exporter:5000', failure: 'endpoints must be distinct')

# An absent or invalid Helm dependency condition can otherwise install a DaemonSet.
%w[dcgm-exporter=null dcgm-exporter.enabled=null].each { |v| render(v, failure: 'dcgm-exporter.enabled') }
%w[false true].each { |v| render(string: "dcgm-exporter.enabled=#{v}", failure: 'dcgm-exporter.enabled') }
render(existing, install, failure: 'choose either')
render(install, 'dcgm-exporter.service.enable=false', failure: 'service.enable')
render(install, 'dcgm-exporter.securityContext.capabilities.add[0]=SYS_ADMIN', failure: 'SYS_ADMIN')
render(install, 'dcgm-exporter.affinity=null', failure: 'node placement')
installed = render(on, install)
raise 'expected one exporter' unless exporter(installed, 'DaemonSet').size == 1 && exporter(installed, 'Service').size == 1
raise 'unexpected ServiceMonitor' unless exporter(installed, 'ServiceMonitor').empty?
raise 'wrong default exporter' unless env(installed, dcgm) == ['release/test-dcgm-exporter:9400']
pod = exporter(installed, 'DaemonSet').first.dig('spec', 'template', 'spec')
raise 'exporter needs its own pod IP' if pod['hostNetwork']
raise 'Linux nodes only' unless pod['nodeSelector'] == {'kubernetes.io/os' => 'linux'}
terms = pod.dig('affinity', 'nodeAffinity', 'requiredDuringSchedulingIgnoredDuringExecution', 'nodeSelectorTerms')
excluded = %w[nvidia.com/gpu.deploy.dcgm-exporter nvidia.com/gpu.deploy.dcgm-exporter-dra]
guards = excluded.map { |key| {'key' => key, 'operator' => 'NotIn', 'values' => ['true']} }
gpu_labels = {'nvidia.com/gpu.present' => 'true', 'kubernetes.azure.com/accelerator' => 'nvidia', 'cloud.google.com/gke-gpu' => 'true'}
expected = gpu_labels.map { |key, value| {'matchExpressions' => [{'key' => key, 'operator' => 'In', 'values' => [value]}] + guards} }
raise 'missing GPU selection or Operator exclusions' unless terms == expected
raise 'unnecessary capabilities' unless Array(pod['containers'].first.dig('securityContext', 'capabilities', 'add')).empty?
%w[NVIDIA_MIG_MONITOR_DEVICES NVIDIA_MIG_CONFIG_DEVICES].each do |name|
  raise 'unexpected MIG access' unless pod['containers'].first['env'].include?({'name' => name, 'value' => ''})
end
configs = exporter(installed, 'ConfigMap').map { |cm| cm.fetch('data') }.reduce({}, :merge)
raise 'missing pod UID' unless YAML.load_stream(configs.fetch('config.yaml')).first.dig('sources', 'kubernetes', 'pod_uid') == true
raise 'unexpected counters' unless configs.fetch('metrics').lines.map { |s| s.split(',').first }.sort == %w[DCGM_FI_DEV_FB_CAPACITY_BYTES DCGM_FI_DEV_FB_USED_BYTES DCGM_FI_DEV_GPU_UTIL_RATIO]
raise 'exporter RBAC' unless exporter(installed, 'ClusterRole').first.fetch('rules') == [{'apiGroups' => [''], 'resources' => ['pods'], 'verbs' => %w[get list watch]}]
custom = render(install, 'dcgm-exporter.affinity=null', 'dcgm-exporter.nodeSelector.pool=gpu',
                'dcgm-exporter.fullnameOverride=gpu-observer', 'dcgm-exporter.namespaceOverride=gpu-system',
                'dcgm-exporter.service.port=9500', 'dcgm-exporter.config.outputs.prometheus.listen=:9500')
raise 'custom exporter address' unless env(custom, dcgm) == ['gpu-system/gpu-observer:9500']

restricted = 'agent.rbac.ingressAutoWire=false'
disabled = render(existing, restricted, string: 'agent.insights.gpu.createDiscoveryRole=false')
raise 'discovery opt-out' unless rbac(disabled) == rbac(render(restricted))
scoped = render('agent.insights.gpu.existingService=null/existing:9400', rocm, role, restricted)
{'null' => 'existing', 'amd-gpu' => 'exporter'}.each do |ns, name|
  access = scoped.find { |d| d['kind'] == 'Role' && d.dig('metadata', 'namespace') == ns }
  expected = [{'apiGroups' => [''], 'resources' => ['services'], 'resourceNames' => [name], 'verbs' => ['get']},
              {'apiGroups' => ['discovery.k8s.io'], 'resources' => ['endpointslices'], 'verbs' => ['list']}]
  raise 'discovery permissions' unless access.fetch('rules') == expected
  binding = scoped.find { |d| d['kind'] == 'RoleBinding' && d.dig('metadata', 'namespace') == ns && d.dig('roleRef', 'name') == access.dig('metadata', 'name') }
  raise 'discovery binding' unless binding.fetch('subjects') == [AGENT]
end
render(role, failure: 'trusted exporter Service')
%w[create readServices readPods].each { |key| render(existing, role, "agent.rbac.#{key}=false", failure: 'Role requires') }
puts 'Insights chart rendering passed'

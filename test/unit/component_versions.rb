# ruby-version-min: 1.8.7

root = File.expand_path('../../src/mod', File.dirname(__FILE__))
guard = Module.new
guard.module_eval(File.read(File.join(root, 'guard.rb')), File.join(root, 'guard.rb'))
report = Module.new
report.module_eval(File.read(File.join(root, 'report.rb')), File.join(root, 'report.rb'))

status = {
  :inject => { :ruby => { :force => {} } },
  :ruby => { :version => '4.0.1', :engine => 'ruby', :prerelease => false },
  :runtime => { :fork => true },
  :bundler => { :rubygems => '4.1.1', :version => '4.1.1', :bundled => true, :locked => true },
  :fs => { :writable => true },
}

%w[4.0.19 4.1.0 4.1.1].each do |rubygems|
  %w[4.0.19 4.1.0 4.1.1].each do |bundler|
    status[:bundler][:rubygems] = rubygems
    status[:bundler][:version] = bundler
    status[:bundler][:simulate_version] = bundler
    raise "Unexpected refusal for #{rubygems}/#{bundler}" unless guard.call(status).nil?
  end
end

[
  [:rubygems, '3.3.26', 'rubygems.version', '3.4+'],
  [:rubygems, '5.0.0', 'rubygems.version', '3.4+'],
  [:version, '2.3.26', 'bundler.version', '2.4+'],
  [:version, '5.0.0', 'bundler.version', '2.4+'],
  [:simulate_version, '5.0.0', 'bundler.version.simulated', nil],
].each do |key, version, reason, minimum|
  status[:bundler].merge!(:rubygems => '4.1.1', :version => '4.1.1', :simulate_version => nil)
  status[:bundler][key] = version
  reasons = guard.call(status)
  raise "Missing refusal #{reason}" unless reasons && reasons.any? { |entry| entry[:reason] == reason }
  text = report.text_for(reason, version)
  raise "Incorrect upper bound: #{text}" unless text.include?('<5.0')
  raise "Incorrect lower bound: #{text}" if minimum && !text.include?(minimum)
  raise "Missing actual version: #{text}" unless text.include?("actual:#{version}")
end

puts 'PASS component version guards and diagnostics'

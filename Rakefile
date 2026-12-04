require "bundler/gem_tasks"
require "rake/testtask"

Rake::TestTask.new(:t) do |t|
  t.libs << "test"
  t.libs << "lib"
  # SuperAirbrake 有自己的 task（不載入 super_tools 其他工具，也要能在 Ruby 2.6／Rails 5.2 跑）
  t.test_files = FileList["test/**/*_test.rb"].exclude("test/super_airbrake/**/*_test.rb")
end

Rake::TestTask.new(:super_airbrake) do |t|
  t.libs << "test"
  t.libs << "lib"
  t.test_files = FileList["test/super_airbrake/**/*_test.rb"]
end

task :default => :test

# frozen_string_literal: true

require 'spec_helper_acceptance'

# puppetlabs-gcc doesn't work on sles
stop_test = (os[:family] == 'sles')

describe 'Acceptance case one', unless: stop_test do
  after :all do
    run_shell('pkill -f tomcat', expect_failures: true)
    run_shell('rm -rf /opt/tomcat*', expect_failures: true)
    run_shell('rm -rf /opt/apache-tomcat*', expect_failures: true)
  end

  let :java_home do
    if os[:family].match?(%r{debian|ubuntu})
      architecture = (os[:arch] == 'aarch64') ? 'arm64' : 'amd64'

      if os[:release].start_with?('9')
        "/usr/lib/jvm/java-8-openjdk-#{architecture}"
      elsif os[:release].start_with?('12') || (os[:family] == 'ubuntu' && os[:release].start_with?('24'))
        "/usr/lib/jvm/java-17-openjdk-#{architecture}"
      else
        "/usr/lib/jvm/java-11-openjdk-#{architecture}"
      end
    elsif os[:family].include?('redhat')
      '/etc/alternatives/java_sdk'
    else
      'undef'
    end
  end

  # NOTE: If tests fail manually apply the below manifest to debug.
  # If it then shows an error regarding the commons-daemon-<daemon_version>-native-src
  #   update the daemon_version variable below to match the version found by navigating to
  #   /opt/apache-tomcat/bin/ and checking the shipped version of commons-daemon-native-src.
  let(:daemon_version) { '1.6.1' }

  context 'Initial install Tomcat and verification' do
    it 'applies the manifest without error' do
      pp = <<-MANIFEST
        class{'java':}

        $java_home = '#{java_home}'

        class jsvc {
          archive { 'commons-daemon-native.tar.gz':
            extract      => true,
            cleanup      => false,
            path         => "/opt/apache-tomcat/bin/commons-daemon-native.tar.gz",
            extract_path => "/opt/apache-tomcat/bin",
            creates      => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src",
          }
          -> exec { 'configure jsvc':
            command  => "JAVA_HOME=${java_home} configure --with-java=${java_home}",
            creates  => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix/Makefile",
            cwd      => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix",
            path     => "/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin:/root/bin:/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix",
            require  => Class['java'],
            provider => shell,
          }
          -> exec { 'make jsvc':
            command  => 'make',
            creates  => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix/jsvc",
            cwd      => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix",
            path     => "/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin:/root/bin:/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix",
            provider => shell,
          }
          -> file { 'jsvc':
            ensure => link,
            path   => "/opt/apache-tomcat/bin/jsvc",
            target => "/opt/apache-tomcat/bin/commons-daemon-#{daemon_version}-native-src/unix/jsvc",
          }
        }

        # The default
        tomcat::install { '/opt/apache-tomcat':
          user           => 'tomcat9',
          group          => 'tomcat9',
          source_url     => '#{TOMCAT9_RECENT_SOURCE}',
          allow_insecure => true,
        }
        -> class { 'jsvc': } ->
        tomcat::instance { 'tomcat_one':
          catalina_base => '/opt/apache-tomcat/tomcat9-jsvc',
          user          => 'tomcat9',
          group         => 'tomcat9',
          java_home     => $java_home,
          use_jsvc      => true,
        }
        tomcat::config::server { 'tomcat9-jsvc':
          catalina_base => '/opt/apache-tomcat/tomcat9-jsvc',
          port          => '80',
        }
        tomcat::config::server::connector { 'tomcat9-jsvc':
          catalina_base         => '/opt/apache-tomcat/tomcat9-jsvc',
          port                  => '80',
          protocol              => 'HTTP/1.1',
          additional_attributes => {
            'redirectPort' => '443'
          },
        }
        tomcat::config::server::connector { 'tomcat9-jsvc-8080':
          catalina_base         => '/opt/apache-tomcat/tomcat9-jsvc',
          port                  => '8080',
          protocol              => 'HTTP/1.1',
          additional_attributes => {
            'redirectPort' => '443'
          },
        }
        tomcat::config::server::connector { 'tomcat9-ajp':
          catalina_base         => '/opt/apache-tomcat/tomcat9-jsvc',
          connector_ensure      => 'absent',
          port                  => '8309',
        }
        tomcat::war { 'war_one.war':
          user  => 'tomcat9',
          group => 'tomcat9',
          catalina_base  => '/opt/apache-tomcat/tomcat9-jsvc',
          war_source     => '#{SAMPLE_WAR}',
          allow_insecure => true,
        }
        tomcat::setenv::entry { 'JAVA_HOME':
          user  => 'tomcat9',
          group => 'tomcat9',
          value => $java_home,
        }
      MANIFEST
      apply_manifest(pp)
    end

    it 'is serving a page on port 80', retry: 5, retry_wait: 10 do
      run_shell('curl --retry 10 --retry-delay 15 localhost:80/war_one/hello.jsp') do |r|
        expect(r.stdout).to match(%r{Sample Application JSP Page})
      end
    end

    it 'is serving a page on port 8080', retry: 5, retry_wait: 10 do
      run_shell('curl --retry 10 --retry-delay 15 localhost:8080/war_one/hello.jsp') do |r|
        expect(r.stdout).to match(%r{Sample Application JSP Page})
      end
    end
  end

  context 'Stop tomcat with verification!!!' do
    it 'applies the manifest without error' do
      pp = <<-MANIFEST
        $java_home = '#{java_home}'

        tomcat::service { 'jsvc-default':
          service_ensure => stopped,
          catalina_home  => '/opt/apache-tomcat',
          catalina_base  => '/opt/apache-tomcat/tomcat9-jsvc',
          use_jsvc       => true,
          java_home      => $java_home,
          user           => 'tomcat9',
        }
      MANIFEST
      apply_manifest(pp)
    end

    it 'is not serving a page on port 80', retry: 5, retry_wait: 10 do
      run_shell('curl --retry 10 --retry-delay 15 localhost:80/war_one/hello.jsp', expect_failures: true) do |r|
        expect(r.exit_code).to eq 7
      end
    end
  end

  context 'Start Tomcat with verification' do
    it 'applies the manifest without error' do
      pp = <<-MANIFEST
        $java_home = '#{java_home}'

        tomcat::service { 'jsvc-default':
          service_ensure => running,
          catalina_home  => '/opt/apache-tomcat',
          catalina_base  => '/opt/apache-tomcat/tomcat9-jsvc',
          use_jsvc       => true,
          java_home      => $java_home,
          user           => 'tomcat9',
        }
      MANIFEST
      apply_manifest(pp, catch_failures: true, acceptable_exit_codes: [0, 2])
    end

    it 'is serving a page on port 80', retry: 5, retry_wait: 10 do
      run_shell('curl --retry 10 --retry-delay 15 localhost:80/war_one/hello.jsp') do |r|
        expect(r.stdout).to match(%r{Sample Application JSP Page})
      end
    end
  end

  context 'un-deploy the war with verification' do
    it 'applies the manifest without error' do
      pp = <<-MANIFEST
        tomcat::war { 'war_one.war':
          catalina_base => '/opt/apache-tomcat/tomcat9-jsvc',
          war_source    => '#{SAMPLE_WAR}',
          war_ensure    => absent,
        }
      MANIFEST
      apply_manifest(pp, catch_failures: true, acceptable_exit_codes: [0, 2])
    end

    it 'does not have deployed the war', retry: 5, retry_wait: 10 do
      run_shell('curl localhost:80/war_one/hello.jsp') do |r|
        expect(r.stdout).to match(%r{The origin server did not find a current representation for the target resource})
      end
    end
  end

  context 'remove the connector with verification' do
    it 'applies the manifest without error' do
      pp = <<-MANIFEST
        $java_home = '#{java_home}'

        tomcat::config::server::connector { 'tomcat9-jsvc':
          connector_ensure => 'absent',
          catalina_base    => '/opt/apache-tomcat/tomcat9-jsvc',
          port             => '80',
          notify           => Tomcat::Service['jsvc-default']
        }
        tomcat::service { 'jsvc-default':
          service_ensure => running,
          catalina_home  => '/opt/apache-tomcat',
          catalina_base  => '/opt/apache-tomcat/tomcat9-jsvc',
          java_home      => $java_home,
          use_jsvc       => true,
          user           => 'tomcat9',
        }
      MANIFEST
      apply_manifest(pp, catch_failures: true, acceptable_exit_codes: [0, 2])
    end

    it 'is not able to serve pages over port 80', retry: 5, retry_wait: 10 do
      run_shell('curl --retry 10 --retry-delay 15 localhost:80', expect_failures: true) do |r|
        expect(r.exit_code).to eq 7
      end
    end
  end
end

require 'yaml'

config_data = YAML.load_file('vagrant/vagrant_config.yaml')

Vagrant.configure("2") do |config|

    config.vm.box = "ubuntu/jammy64"

    bridge_iface = ENV["BRIDGE_IFACE"].to_s.strip
    bridge_iface = "enp1s0f1" if bridge_iface.empty?

    config_data['nodes'].each do |name, details|
        ip = details['ip']
        raise "❌ IP address for #{name} is not set. Please check vagrant_config.yaml" unless ip && !ip.empty?
        role = details['role']
        raise "❌ Role for #{name} is not set. Please check vagrant_config.yaml" unless role && !role.empty?
        raise "❌ Role #{role} is not supported. Please check vagrant_config.yaml" unless ['master', 'worker'].include?(role)

        config.vm.define name do |node|
            node.vm.hostname = name
            node.vm.boot_timeout = 180

            # Add bridged adapter; this will be used for all communication after the initial conifguration.
            node.vm.network "public_network", bridge: bridge_iface, auto_config: false, adapter: 2

            node.vm.provider "virtualbox" do |vb|
                vb.name = name
                vb.memory = details['memory'] || 2048
                vb.cpus = details['cpus'] || 2
                vb.customize ["modifyvm", :id, "--nicpromisc2", "allow-all"]
                vb.customize ["modifyvm", :id, "--uartmode1", "disconnected"]
                vb.customize ["modifyvm", :id, "--macaddress2", "auto"]
                vb.customize ["modifyvm", :id, "--audio", "none"]                # No audio
                vb.customize ["modifyvm", :id, "--usb", "off"]                   # No USB controller
                vb.customize ["modifyvm", :id, "--usbehci", "off"]               # No EHCI USB
                vb.customize ["modifyvm", :id, "--usbxhci", "off"]               # No xHCI USB
                vb.customize ["modifyvm", :id, "--clipboard", "disabled"]        # No shared clipboard
                vb.customize ["modifyvm", :id, "--draganddrop", "disabled"]      # No drag-and-drop
                vb.customize ["modifyvm", :id, "--mouse", "none"]                # No mouse emulation
                vb.customize ["modifyvm", :id, "--keyboard", "ps2"]              # Use basic keyboard
                vb.customize ["modifyvm", :id, "--accelerate3d", "off"]          # No 3D acceleration
                #vb.customize ["modifyvm", :id, "--accelerate2dvideo", "off"]     # No 2D acceleration
                vb.customize ["modifyvm", :id, "--vram", "16"]                   # Minimal video RAM
                vb.customize ["modifyvm", :id, "--uartmode1", "disconnected"]    # Disable serial port
                #vb.customize ["storagectl", :id, "--name", "IDE Controller", "--remove"]
                #vb.customize ["storageattach", :id, "--storagectl", "IDE Controller", "--port", "1", "--device", "0", "--type", "dvddrive", "--medium", "none"]
            end

            node.vm.synced_folder "shared", "/vagrant/shared", type: "virtualbox"
            if role == "master"
                node.vm.synced_folder "manifests", "/vagrant/manifests", type: "virtualbox"
                node.vm.provision "shell", path: "scripts/master.sh", env: {
                    "STATIC_IP" => ip,
                    "OIDC_ISSUER_URL" => config_data['oidc']['issuer_url']
                }
                azure_env = { "AZURE_TENANT_ID" => config_data.dig('azure', 'tenant_id').to_s }
                node.vm.provision "workload-identity", type: "shell", run: "never",
                    path: "scripts/azure.sh", args: ["workload-identity"], env: azure_env
                node.vm.provision "external-secrets", type: "shell", run: "never",
                    path: "scripts/azure.sh", args: ["external-secrets"], env: azure_env.merge(
                        "AZURE_CLIENT_ID" => config_data.dig('azure', 'external_secrets', 'client_id').to_s,
                        "AZURE_VAULT_NAME" => config_data.dig('azure', 'external_secrets', 'vault_name').to_s
                    )
                node.vm.provision "gateway-tls", type: "shell", run: "never",
                    path: "scripts/gateway-tls.sh", args: Array(config_data['tls_certificates'])
                node.vm.provision "gateway", type: "shell", run: "never",
                    path: "scripts/gateway.sh", args: Array(config_data['tls_certificates']),
                    env: { "API_HOST" => ip, "HUBBLE_LISTENER" => config_data['hubble_listener'].to_s }
                node.vm.provision "argocd", type: "shell", run: "never",
                    path: "scripts/argocd.sh", env: {
                        "ARGOCD_LISTENER" => (config_data['argocd_listener'] ||
                            config_data['hubble_listener'] || Array(config_data['tls_certificates']).first).to_s
                    }
                github = config_data.dig('argocd', 'github') || {}
                node.vm.provision "argocd-repository", type: "shell", run: "never",
                    path: "scripts/argocd-repository.sh", env: {
                        "GITOPS_REPOSITORY" => github['repository'].to_s,
                        "GITHUB_APP_ID" => github['app_id'].to_s,
                        "GITHUB_INSTALLATION_ID" => github['installation_id'].to_s,
                        "GITHUB_KEY_SECRET" => github['private_key_secret'].to_s
                    }
            elsif role == "worker"
                node.vm.provision "shell", path: "scripts/worker.sh", env: {
                    "STATIC_IP" => ip
                }
            end
        end
    end
end

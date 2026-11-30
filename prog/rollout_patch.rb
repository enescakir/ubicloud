# frozen_string_literal: true

class Prog::RolloutPatch < Prog::Base
  semaphore :pause
  frame_reader :concurrency, :custom_kernel_version
  frame_accessor :todo, :in_progress, :completed

  # vm_host_ids: The hosts to patch, in this order.
  # concurrency: The number of hosts that are patched at the same time.
  # custom_kernel_version: The custom kernel that the hosts install, see
  #   Prog::Vm::HostNexus::CUSTOM_KERNELS. false goes back to the stock
  #   kernel. nil applies the patch only, and the hosts keep their kernel.
  def self.assemble(vm_host_ids:, concurrency:, custom_kernel_version: nil, started_by: nil)
    if custom_kernel_version
      VmHost.where(id: vm_host_ids).distinct.select_map([:os_version, :arch]).each do |os_version, arch|
        unless Prog::Vm::HostNexus::CUSTOM_KERNELS.key?([os_version, arch, custom_kernel_version])
          fail "No custom kernel #{custom_kernel_version} for #{os_version} #{arch}"
        end
      end
    end

    Strand.create(
      prog: "RolloutPatch",
      label: "wait",
      stack: [{
        "todo" => vm_host_ids,
        "in_progress" => [],
        "completed" => [],
        "concurrency" => concurrency,
        "custom_kernel_version" => custom_kernel_version,
        "started_by" => started_by,
      }],
    )
  end

  # The patch semaphore drains the host, waits until its VMs are gone, and
  # patches and reboots it. The host is done when it is back at wait without
  # the semaphores of that flow. Pause stops new hosts, not started ones.
  label def wait
    done = Strand.where(id: in_progress, label: "wait")
      .exclude(id: Semaphore.where(name: %w[patch graceful_reboot]).select(:strand_id))
      .select_map(:id)
    patching = in_progress - done
    pop "rollout completed" if todo.empty? && patching.empty?

    starting = pause_set? ? [] : todo.first(concurrency - patching.size)
    unless starting.empty?
      Prog::Vm::HostNexus.set_custom_kernel_version(starting, custom_kernel_version) unless custom_kernel_version.nil?
      Semaphore.incr(starting, :patch)
    end

    self.completed = completed + (in_progress & done)
    self.todo = todo.drop(starting.size)
    self.in_progress = patching + starting

    nap 60
  end
end

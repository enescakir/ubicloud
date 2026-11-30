# frozen_string_literal: true

require_relative "../model/spec_helper"

RSpec.describe Prog::RolloutPatch do
  subject(:nx) { described_class.new(st) }

  let(:hosts) {
    Array.new(3) do
      host = create_vm_host(os_version: "ubuntu-24.04")
      Strand.create_with_id(host, prog: "Vm::HostNexus", label: "wait", stack: [{}])
      host
    end
  }
  let(:host_ids) { hosts.map(&:id) }
  let(:st) { described_class.assemble(vm_host_ids: host_ids, concurrency: 2) }
  let(:version) { Prog::Vm::HostNexus::CUSTOM_KERNELS.keys.first.last }

  def patch_semaphores
    Semaphore.where(name: "patch").select_order_map(:strand_id)
  end

  def frame
    nx.strand.stack.first.slice("todo", "in_progress", "completed")
  end

  describe ".assemble" do
    it "creates a strand that patches the hosts" do
      expect(st.prog).to eq("RolloutPatch")
      expect(st.label).to eq("wait")
      expect(st.stack).to eq([{
        "todo" => host_ids,
        "in_progress" => [],
        "completed" => [],
        "concurrency" => 2,
        "custom_kernel_version" => nil,
        "started_by" => nil,
      }])
    end

    it "accepts a custom kernel for the hosts" do
      st = described_class.assemble(vm_host_ids: host_ids, concurrency: 2, custom_kernel_version: version, started_by: "admin")
      expect(st.stack.first.values_at("custom_kernel_version", "started_by")).to eq([version, "admin"])
    end

    it "accepts false to go back to the stock kernel" do
      st = described_class.assemble(vm_host_ids: host_ids, concurrency: 2, custom_kernel_version: false)
      expect(st.stack.first["custom_kernel_version"]).to be(false)
    end

    it "fails if a host has no entry for the custom kernel" do
      hosts.last.update(arch: "arm64")
      expect {
        described_class.assemble(vm_host_ids: host_ids, concurrency: 2, custom_kernel_version: version)
      }.to raise_error(RuntimeError, "No custom kernel #{version} for ubuntu-24.04 arm64")
      expect(Strand.where(prog: "RolloutPatch").count).to eq(0)
    end
  end

  describe "#wait" do
    it "starts the patch on as many hosts as the concurrency" do
      expect { nx.wait }.to nap(60)
      expect(patch_semaphores).to eq(host_ids.first(2).sort)
      expect(frame).to eq("todo" => host_ids.last(1), "in_progress" => host_ids.first(2), "completed" => [])
      expect(Strand.where(id: host_ids).select_map(:stack)).to all(eq([{}]))
    end

    it "sets the custom kernel version on the started hosts" do
      refresh_frame(nx, new_values: {"custom_kernel_version" => version})
      expect { nx.wait }.to nap(60)
      expect(host_ids.map { Prog::Vm::HostNexus.custom_kernel_version(it) }).to eq([version, version, nil])
    end

    it "sets false on the started hosts to go back to the stock kernel" do
      refresh_frame(nx, new_values: {"custom_kernel_version" => false})
      expect { nx.wait }.to nap(60)
      expect(host_ids.map { Prog::Vm::HostNexus.custom_kernel_version(it) }).to eq([false, false, nil])
    end

    it "waits while the hosts are patched" do
      refresh_frame(nx, new_values: {"todo" => host_ids.last(1), "in_progress" => host_ids.first(2)})
      Semaphore.incr(host_ids[0], :patch)
      Strand.where(id: host_ids[1]).update(label: "patch")

      expect { nx.wait }.to nap(60)
      expect(frame).to eq("todo" => host_ids.last(1), "in_progress" => host_ids.first(2), "completed" => [])
      expect(patch_semaphores).to eq([host_ids[0]])
    end

    it "waits until the graceful reboot is done" do
      refresh_frame(nx, new_values: {"todo" => [], "in_progress" => host_ids.first(1)})
      Semaphore.incr(host_ids[0], :graceful_reboot)

      expect { nx.wait }.to nap(60)
      expect(frame).to eq("todo" => [], "in_progress" => host_ids.first(1), "completed" => [])
    end

    it "starts the next host when a host is done" do
      refresh_frame(nx, new_values: {"todo" => host_ids.last(1), "in_progress" => host_ids.first(2)})
      Semaphore.incr(host_ids[1], :patch)

      expect { nx.wait }.to nap(60)
      expect(frame).to eq("todo" => [], "in_progress" => host_ids.drop(1), "completed" => host_ids.first(1))
      expect(patch_semaphores).to eq(host_ids.drop(1).sort)
    end

    it "does not start new hosts when paused" do
      refresh_frame(nx, new_values: {"todo" => host_ids.last(1), "in_progress" => host_ids.first(2)})
      Semaphore.incr(host_ids[1], :patch)
      nx.incr_pause

      expect { nx.wait }.to nap(60)
      expect(frame).to eq("todo" => host_ids.last(1), "in_progress" => [host_ids[1]], "completed" => host_ids.first(1))
      expect(patch_semaphores).to eq([host_ids[1]])
    end

    it "pops when all hosts are done" do
      refresh_frame(nx, new_values: {"todo" => [], "in_progress" => host_ids.last(1), "completed" => host_ids.first(2)})
      expect { nx.wait }.to exit({"msg" => "rollout completed"})
    end
  end
end

# Logging in to animal over SSH: post-quantum keys.
#
# sshd itself, with passwords off, is in modules/nixos/security.nix, as for
# every machine. This file is what animal does differently.
# tests/animal_ssh_vm.nix (its header says how) tries it on a running system.
{ ... }:

{
  # The keys that get in: the laptop's, an ML-DSA-44 + Ed25519 hybrid.
  # Also, a key for the OnePlus15 mobile device.
  # It replaces the list every other machine has (modules/nixos/users.nix).
  users.users.martin.openssh.authorizedKeys.keys = [
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAmRsze6b01rkX8Xed2ssb4Hp87vlrTHgIfL1TuehwDWee1o7cj7DZvhUQmS+0T+A3vaI9r830XkuJmlvmqxXId+uptOkEoH918gpyhdE3RT44ObK8/HJysrKnXuLU2qZQK7fCfWh80qMKcrJoa+QIN8pCObGS+6lfFq1LQ+pB2fMuCQtH9vf/77JHxUprxCsXlFKx7tr6kcQhMcb95p5w68aHJO65Km6erPbXeKg7QPkcKYyjMK67Wmb3uEPbn7Lvb/F4PqmkiGGo2fjpKObXeEHQZQWYsq9BEi23xLd46PG1Hb9UJjAjTsER3B7O0J2wSNAYlvHeeVdPOnGWgQG/CKi6OjRl/E8887y2sPmBB/54l/wnJBRTfhAvXKK9ksqmsYLFN3jBJfGXextqEUI/mVH2YLib+4d1HDpyIxgOZQ0aUjMY+aZLnYbq8HAt/8XetArC59VnjuPiG2XlWYElf5pv5dlHbQ6oDX299yi05yWCr1wuHG01l7nBEkEdCnvm78tDO7vqt1UMji1Bv4nrf/SZR/CrMJH9YkMlfFRXs400eKXyckydXdva7O0B6dgUESDfU2WM9LCQw5HTNQ9eIGVsmq0h2eDEJUPY3mK/7ngampqIShY18wkuXwoOjIrrGL0mNUWQAmjka/pEfQhi6Ws4A4TBoUSLs87FORiX7fbDkyey4q0ilPWK5NJYqh+fU2D89RM+OeTv6FsSj7wFkb23zPU4RRaw8R2RFv0p0SnMnrKeFUBupa8v+l7yhoHq45bnuyyO/cFqELnAkuKvLZDyF0L5v3vQWs17C/HbdqbCBf4878LHeqA3ZxPEPDVjV9jWXsnYdWbsBpTj/8RVDBJhryF8b/RcwVcUc95LYgGFUYyaIWwiW1zR22zCRp4Lj9ws4eU6Zn9bTFj+90fNup9mYDFDeZUV6AjMsT8Mj9+Nc/PnW6YqmcKqrcAXFpG6AvFdvf3bxcA4f/vLoh3O9uhj4nJ4XSvQthueiJWMtteb1f5VbtYg+HCIUCkNJlgvayWUPia3O50M33nndDSXjJp2kfodGJPOsW1fvIv2BWfBAUSXgzofNeCljGYjewEuYQuRNdJYWhVLf4Z4JXSyJ/ygUtCgzteZlu4SE8nQ9hFvTMdScQsv2YGdFSFfQNuaRpTWok5NIpxeZEjyaDOEC4O29N/x4Dg7ANJnxvLkWUtfAl60wZhPnGlRHWtUgfMAcdyv37NQRddybxSJU49t/RXGec+c1ebaJcz+AzGmW6ips0tss/s4fT+RvcMnF25Kj1GEj7fpUq6ZsEo/CMkZh9q9IU+u3X4bhfZTrQHtn/vt8QfOXrQf6XY5TCUOTlop/szRSti6qpCFkFoOB9H99BeG3cwTE5ZRJsiKTCLb+IkBv3HAAZi8pUiH5idmKKOKnaTG2/4jlbCTJeigf4Vgc/v7wzrtz4FUEZ8MlNJtfu/AgXTtt109YPFpF8yxwvqfwjJ1YAR1FIXmg+vMJG3CzIGujLdecgMfINyw2OS5EX4mDucxKd5oaut65DZWB68CYdP3cID/p1P5lAo0ifO47CxUVmiG6qTvgXVtk+OsBJmjMRIphC0RtOn7AosK8UVLKksFBZp2x2BOR+gpR/P33WTc+EZkJoDQv47n6mw+Lg7yyaAc8yzzf37gjvxSZiP4p8o3DomE8ZQ4Utgf0wmLbxAfjYpSInP1eNKEYe0kpaqQn7Zyzo7nmqcbb+UflcZqM1QUd/JI17QU3YOqcFPOzR5zGCUmbDui8ctGY1ROskaej+XFGE9jnV1UxW7stYDF martin@OnePlus15-Haven"
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAmv0w4zFpi6dgXXBJKRRC6chmoYaJYh5ubRjhnmZrh9/jEn79FNf2daz5DHmLxW58Jgqkx5R7dFisE4JviQFF/pKQNHRI/rdByMKpYDucxiXgbA1KbUxt0RGhWcfdJggnN+MDVe8Sg9WBQuFQeV+u3qcfWuMYKY8QY2k2HMMiRXRPAqsz5TZGI3baJu1WfZ64BRVUccYDTBSjGlDdDbyRTQViWSaY9fiD06s6TEmmT5vMEDud4rXn4VRmbG930KCcwaEznSOuRXy01HNByWWTIwlEtdGvO9+6XmmxrUGirhTi37Uz6eT+zOd2Sx4Wjqvmbhlo69F1PxN1bd8lhiaMqIxa7ITu2N9DqmvYw98+atx269DH+eGWzqBKjTuD9iVbcHb6+ebquYcdROUGUjje8ClziBpTlDPPRTE/7j0WpWwtuUXNI0sklyMQQ1P22jLD9XhYy2oa623sqBKCQEOhCkJxrjeaADJoDPI5VINLqBoUc5S0p1RpuEU/riMMgCkb8WdEiSKXFh5zVBUFWK7dzuU/qtz9y/0Jxtkg4ETqHO+yUsGH5g/KcON/xJb2464F9JEkK/Zvt9UqCmgLBzzdiubi53kNR6lFC7cpPlEzTSaFsl2uy4oSXpuEPXlhqwlnQ4Q8O8IUACwyP9zucqW5VMCbby2yqRnyAvqVdIxuU1kCYWQgS9ZJGLp9u82T/SyJcNDJHJzn2gieKj9LSmwC9rdAvyK5v5L7/KR7oW7ByF3SI2F9OiKLnGzweqHgklYezJewC9huHcxZpVAr17751ZYhELKTpdAIv0ylPgR4zKpP7xTWus/cHHsFqDb4stTXGDF74l6L3VaXOJeYrkMY0KA2i1s3zrOBXNP7VuL4GawzovqRy9St1cM5LLM9oeAXyL7pUBUOEVCXe5zGUWq5TcxpcAT+ARrlGpugXv4JKnRn4i5Vt0nmyAyp1K+ku1AWOKYFu4EgCeabm1ftPa9wLvAO+Dou2skATlZyDl2W/gbndTkojdkW/qIVFy/6GzqQ3fupYaTZESrzFMY+horOdqzlbm6R1QmgXuaRCPhqWI/Bg44pQWlmFphD0wf6vAmym8wKeOQHj2TLTAZyGRWfeF6NErsBNVuV7CxZqBkn02cJYj20q4v1sbOk9sFwiO1yHblJJO8yu90TSzl7yg8FGCLUbUjLpnC+a0AKQaqZemWB/RQzrwriBDXNi0qg6jL9a8tBfEpijLuW3LfyE3GvrN9YyheqX7E2VXZcLMy/zuxsaVwpFOnS87UsXEo/Cupo2umIbqtF3gUIcrB6hqx1dR3U+ra1wZADRQmMmj58Mg8QyWapqdtbls8Vt2FpAF1Qs7sFyNVat2x4MwPQL1CycgcE5GvmGVtwtFy2wb/JM/YQFxrIVn/qKKGSr1LTxc7XxZcBtP5LTFhxeRLFTwhprbSQyqbAfGd63uPQiqzW+UR9pD+RuiKJcFGNQ+5E6d1WoRrlJgkyP1Swa8IgavAcbFKjJNAyAIkReFfkfUds2eEWl8sKKvdRLrNjAE0A6TchI2dwhi8IITYX3xDWQVYHGogBAkR3yN4QCLZFhzNTMp8Jl0BcS5Zp+F+muHWqYRrFz7+s3CPm7dz8jgr/50RSwgU8QdM9VX8n1h3qwiQgC2kNQj1aC/MJIMOSKXCcTkEiPidKk0zmpz1zJjTMr7yp2YMJNZZnT1QO9YugssK9NJe6z221+/MdejeLHKuMTR2/q45WgQIvha3wr+cf1e3spbuwNiuEjG+ZE4XNW4hrs+cGmtlefXJc6NcWjYa6SgSw martin@animal"
  ];

  # ...and the list above is the whole of it. sshd otherwise reads
  # ~/.ssh/authorized_keys as well, where a key added by hand would work
  # without ever appearing here.
  services.openssh.authorizedKeysInHomedir = false;

  services.openssh.ports = [2226];

  # No other kind of key is accepted, on the list or not...
  services.openssh.settings.PubkeyAcceptedAlgorithms = "ssh-mldsa44-ed25519";

  # ...and the session's own keys are agreed only by an exchange with a
  # post-quantum half. The stock list prefers these already but falls back
  # to older ones; this is that list without the fallbacks. The exchange is
  # the part that matters against traffic recorded now and decrypted later.
  services.openssh.settings.KexAlgorithms = [
    "mlkem768x25519-sha256"
    "sntrup761x25519-sha512"
    "sntrup761x25519-sha512@openssh.com"
  ];

  # The key the machine proves its own identity with: post-quantum as well,
  # and the only one it offers. sshd-keygen.service made it the first time
  # sshd started with it listed. The RSA and Ed25519 keys animal was
  # installed with are still in /etc/ssh, unused; a machine that knows
  # animal only by one of those refuses to connect until its record is
  # replaced (ssh-keygen -R animal, then check the new fingerprint against
  # ssh-keygen -lf /etc/ssh/ssh_host_mldsa44_ed25519_key.pub here).
  services.openssh.hostKeys = [
    { type = "mldsa44-ed25519"; path = "/etc/ssh/ssh_host_mldsa44_ed25519_key"; }
  ];
}

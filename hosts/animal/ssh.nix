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
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAW62CGPSmNr5+1M5360+70RG8DrnoFb8cNUJ/7Ed3+uvQ+hT7llC/vCVg0tf5cAOjBhLSIHOnshL9lENToxA4N8bF6QNcTHxTZ/Uwg+1bRngxZL30Q7VEbjb7dVxRq0oN18OFLZiD6/AvgTAPbNLXFLDFiEfkphFOVdJcYf5PD3BtOl3xawvU1EUK/fmRG167RJb48lAu4+h7aQahcyZSagcrDXDLp3TNxe9Lse3ScKfPMSGbRo23dmarbfqooXU2qAtD3/uRe06a5abSECWVrJfL8eH+4U5CXBnoE+STXZ3l0b+s572y2Ylr4Epr+sSUlOHscd5yGkah568k21WLpRThBYba00EU5AnWPbMdYLaTSTCZ0TAbN2lzeWVnMJr0IqFAstX28RRglDAoyodxTIKQn7tFYZfFtz18ubDGRF/kKr4Dg9/Fy8NzyqcCuTQrHt2iT7lCgUzAzsh+SySXnRUVz+2kTKVn6Gn6RbnWL2dsHiNnzQ/XsZlctNcz+Wxp/wSqZnd5NsMa6wZtkJgoGnWVQJL6n+bmSNkURvVwKnTUI0LKEs3bevq0vs0vyAE3oJwm9wm0NcmY6xxE014ODQejU1PbBgI/2e+nzSvaDPFO1ZExjnfPCktQRqDyb2ErMNsHz4kTy0eTUb6u2kq/Y7HX/2sKpBzetRDr1zA0JXEf5HQiaGtAWLliEmZoQR7Bl9xNv/VfodaJFDF4FLYnrb/Gjis3o8AeMOoX+J6H2NYsMzOAsEgtGhGktA4rPbOZLjVtdckiFdEBSoc568VrdJhrbWLdoRCET7NRrl1wpYz0LtY/e66elT1An/jB5RVVPaDh8t6XYyptEZbduiLVU9tYdYPc00QJqD1/wY+lQN+i0v+ASOkCNU0XJ6EumB/JbWRoJzNYzseQOey8mNcws5IV9UjE0Jey7d4bmEhgbCaatka4UdK0rD2szEBlhI6yR4gc/D6v1a62vZ3CXFupTPAdaCTLng2Lq5goOOLevencv+dIxriK3PTliOkV6pnlZT9Yeyb+DP5dSFspXDAQXnhk6fHkcXKvfsBU9EhrNGXrskT3Qc4H2nvenezOQecsSKQlEDxixfNFY9ukr6n1kGIDperW9gskiPWub2urAVUPumJyRSlgnEs4dpSertnFKm4CM6WjZW54TNGk8kV77D47JpIAJFvLu29W6Q96g9qS+RoRAXXt49cKJ3WvDqD2JZrQb5kEdJDlkQCsDiLANUpNF73e5SQGJxDovoICQ3XeWS5jSraNX5iLbKB2+hZ6mUrCLEydPxpuJhsHr1u6SaX/pNh+4GMU6RDrAKwepCQbZ6i0Zot++qNLOJKC2/q9jOb6CnWhi0/lWuEii3aI55P3g7oxtJ1P618IenNKvPryFr8KONnrUDWcZBWYlNnm72IsrtUs31NXJdnpK+izg7m8yJDNpAKqvOlW7YtBsR+etTQC5GHgnUjLd2munq8K0cbsmaLpoDurs0yxGwnY6UZ5O1ppVd3aFvxVJ3IlUad2kMJthJ2eTaoeJ3AFsCc1UEQHonsEbEO9OguVfvELJUxX01wlU8TgQ7n14yq8hJPxszbG93/4FiegTPDF6MQscnO1RgJQ9vLLogzy6Fr9zR1V1ngG3bIOhOLKbVRDENk2cUWbGtVt9QDnNqrAqsMT4vbubgM/pdE0o7ifyTLYdCl7BW9d7NBL2FKnPof4PyuqPHxqVGADD6y2VE3WmPi1uvRVzCvXeplO8+XK6ta6pL3orINM+LZXCt1gs8qdWvtyFNQf/7rntl0W+6cTVXri martin@nixos"
    "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAmRsze6b01rkX8Xed2ssb4Hp87vlrTHgIfL1TuehwDWee1o7cj7DZvhUQmS+0T+A3vaI9r830XkuJmlvmqxXId+uptOkEoH918gpyhdE3RT44ObK8/HJysrKnXuLU2qZQK7fCfWh80qMKcrJoa+QIN8pCObGS+6lfFq1LQ+pB2fMuCQtH9vf/77JHxUprxCsXlFKx7tr6kcQhMcb95p5w68aHJO65Km6erPbXeKg7QPkcKYyjMK67Wmb3uEPbn7Lvb/F4PqmkiGGo2fjpKObXeEHQZQWYsq9BEi23xLd46PG1Hb9UJjAjTsER3B7O0J2wSNAYlvHeeVdPOnGWgQG/CKi6OjRl/E8887y2sPmBB/54l/wnJBRTfhAvXKK9ksqmsYLFN3jBJfGXextqEUI/mVH2YLib+4d1HDpyIxgOZQ0aUjMY+aZLnYbq8HAt/8XetArC59VnjuPiG2XlWYElf5pv5dlHbQ6oDX299yi05yWCr1wuHG01l7nBEkEdCnvm78tDO7vqt1UMji1Bv4nrf/SZR/CrMJH9YkMlfFRXs400eKXyckydXdva7O0B6dgUESDfU2WM9LCQw5HTNQ9eIGVsmq0h2eDEJUPY3mK/7ngampqIShY18wkuXwoOjIrrGL0mNUWQAmjka/pEfQhi6Ws4A4TBoUSLs87FORiX7fbDkyey4q0ilPWK5NJYqh+fU2D89RM+OeTv6FsSj7wFkb23zPU4RRaw8R2RFv0p0SnMnrKeFUBupa8v+l7yhoHq45bnuyyO/cFqELnAkuKvLZDyF0L5v3vQWs17C/HbdqbCBf4878LHeqA3ZxPEPDVjV9jWXsnYdWbsBpTj/8RVDBJhryF8b/RcwVcUc95LYgGFUYyaIWwiW1zR22zCRp4Lj9ws4eU6Zn9bTFj+90fNup9mYDFDeZUV6AjMsT8Mj9+Nc/PnW6YqmcKqrcAXFpG6AvFdvf3bxcA4f/vLoh3O9uhj4nJ4XSvQthueiJWMtteb1f5VbtYg+HCIUCkNJlgvayWUPia3O50M33nndDSXjJp2kfodGJPOsW1fvIv2BWfBAUSXgzofNeCljGYjewEuYQuRNdJYWhVLf4Z4JXSyJ/ygUtCgzteZlu4SE8nQ9hFvTMdScQsv2YGdFSFfQNuaRpTWok5NIpxeZEjyaDOEC4O29N/x4Dg7ANJnxvLkWUtfAl60wZhPnGlRHWtUgfMAcdyv37NQRddybxSJU49t/RXGec+c1ebaJcz+AzGmW6ips0tss/s4fT+RvcMnF25Kj1GEj7fpUq6ZsEo/CMkZh9q9IU+u3X4bhfZTrQHtn/vt8QfOXrQf6XY5TCUOTlop/szRSti6qpCFkFoOB9H99BeG3cwTE5ZRJsiKTCLb+IkBv3HAAZi8pUiH5idmKKOKnaTG2/4jlbCTJeigf4Vgc/v7wzrtz4FUEZ8MlNJtfu/AgXTtt109YPFpF8yxwvqfwjJ1YAR1FIXmg+vMJG3CzIGujLdecgMfINyw2OS5EX4mDucxKd5oaut65DZWB68CYdP3cID/p1P5lAo0ifO47CxUVmiG6qTvgXVtk+OsBJmjMRIphC0RtOn7AosK8UVLKksFBZp2x2BOR+gpR/P33WTc+EZkJoDQv47n6mw+Lg7yyaAc8yzzf37gjvxSZiP4p8o3DomE8ZQ4Utgf0wmLbxAfjYpSInP1eNKEYe0kpaqQn7Zyzo7nmqcbb+UflcZqM1QUd/JI17QU3YOqcFPOzR5zGCUmbDui8ctGY1ROskaej+XFGE9jnV1UxW7stYDF martin@OnePlus15-Haven"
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

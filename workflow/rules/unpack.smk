# <name>.parts.<algo> -> check parts -> join, decompress, untar -> check files -> <outdir>/<folder>


rule unpack:
    input:
        lambda w: [f"{UNPACK_OUT}/{name}.restored.txt" for name in read_archives()],


rule verify_archive:
    input:
        archive_file("parts"),
    output:
        temp(f"{UNPACK_OUT}/{{name}}.archive_ok.txt"),
    log:
        f"{LOGS}/unpack/{{name}}.verify_archive.log",
    threads: config["threads"]["hash"]
    conda:
        "../envs/unpack.yaml"
    container:
        container_for("unpack")
    shell:
        "bash {SCRIPTS:q}/verify_hashes.sh --manifest {input:q} --threads {threads} "
        "--report {output:q} 2>&1 | tee {log:q}"


rule unpack_archive:
    input:
        ok=rules.verify_archive.output,
        parts=archive_file("parts"),
        files=archive_file("files"),
    output:
        f"{UNPACK_OUT}/{{name}}.restored.txt",
    log:
        f"{LOGS}/unpack/{{name}}.unpack_archive.log",
    threads: config["threads"]["hash"]
    conda:
        "../envs/unpack.yaml"
    container:
        container_for("unpack")
    shell:
        "bash {SCRIPTS:q}/unpack_archive.sh --parts {input.parts:q} --files {input.files:q} "
        "--name {wildcards.name:q} --threads {threads} --dest {UNPACK_OUT:q} "
        "--report {output:q} 2>&1 | tee {log:q}"

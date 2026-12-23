# folder -> <name>.files.<algo> -> <name>.<format>.part-* + <name>.parts.<algo> -> <name>.verified.txt


rule pack:
    default_target: True
    input:
        pack_targets,


# The source folder is a param, not an input: Snakemake only sees a folder's own mtime, and
# deleting a packed folder must not invalidate its archive. Repack with --forcerun hash_files.
rule hash_files:
    input:
        blacklist=lambda w: FOLDERS[w.name]["blacklist"] or [],
    output:
        manifest=f"{PACK_OUT}/{{name}}/{{name}}.files.{HASH}",
        list=temp(f"{PACK_OUT}/{{name}}/{{name}}.filelist"),
        stat=temp(f"{PACK_OUT}/{{name}}/{{name}}.filestat"),
    params:
        source=lambda w: FOLDERS[w.name]["path"],
        algo=HASH,
    log:
        f"{LOGS}/pack/{{name}}.hash_files.log",
    threads: config["threads"]["hash"]
    conda:
        "../envs/pack.yaml"
    container:
        container_for("pack")
    shell:
        "bash {SCRIPTS:q}/hash_files.sh --source {params.source:q} --blacklist={input.blacklist:q} "
        "--algo {params.algo} --threads {threads} --manifest {output.manifest:q} "
        "--list {output.list:q} --stat {output.stat:q} 2>&1 | tee {log:q}"


# The number of parts is unknown beforehand; <name>.parts.<algo> stands for them.
rule pack_folder:
    input:
        blacklist=lambda w: FOLDERS[w.name]["blacklist"] or [],
        manifest=rules.hash_files.output.manifest,
        list=rules.hash_files.output.list,
        stat=rules.hash_files.output.stat,
    output:
        parts=f"{PACK_OUT}/{{name}}/{{name}}.parts.{HASH}",
    params:
        source=lambda w: FOLDERS[w.name]["path"],
        algo=HASH,
        format=FORMAT,
        level=config["pack"]["level"] or "default",
        split_size=config["pack"]["split_size"],
    log:
        f"{LOGS}/pack/{{name}}.pack_folder.log",
    threads: config["threads"]["compress"]
    conda:
        "../envs/pack.yaml"
    container:
        container_for("pack")
    shell:
        "bash {SCRIPTS:q}/pack_folder.sh --source {params.source:q} --blacklist={input.blacklist:q} "
        "--list {input.list:q} --stat {input.stat:q} --manifest {input.manifest:q} "
        "--name {wildcards.name:q} --format {params.format} --level {params.level} "
        "--split-size {params.split_size} --algo {params.algo} --threads {threads} "
        "--out {output.parts:q} 2>&1 | tee {log:q}"


# Part hashes are taken from the stream while it is written; this reads the parts back from disk.
rule verify_parts:
    input:
        rules.pack_folder.output.parts,
    output:
        f"{PACK_OUT}/{{name}}/{{name}}.verified.txt",
    log:
        f"{LOGS}/pack/{{name}}.verify_parts.log",
    threads: config["threads"]["hash"]
    conda:
        "../envs/pack.yaml"
    container:
        container_for("pack")
    shell:
        "bash {SCRIPTS:q}/verify_hashes.sh --manifest {input:q} --threads {threads} "
        "--report {output:q} 2>&1 | tee {log:q}"

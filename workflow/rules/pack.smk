# Keep all intermediate files outside the published archive. A failed job
# must never let Snakemake remove part of an earlier generation.
STAGING = f"{PACK_OUT}/.repo_comp"


rule pack:
    default_target: True
    input:
        pack_targets,
    run:
        # Parts are dynamic outputs. Even a cached pack must report missing files.
        for name, (folder, algo) in read_archives(packed_folders()).items():
            checked_manifest(folder, name, algo, check_files=True)


# The source folder is a param, not an input: Snakemake only sees a folder's own mtime, and
# deleting a packed folder must not invalidate its archive. Repack with --forcerun hash_files.
rule hash_files:
    input:
        blacklist=lambda w: FOLDERS[w.name]["blacklist"] or [],
    output:
        manifest=temp(f"{STAGING}/{{name}}.files.{HASH}"),
        list=temp(f"{STAGING}/{{name}}.filelist"),
        stat=temp(f"{STAGING}/{{name}}.filestat"),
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


# update() leaves the existing verification report in place while the new
# generation is staged, verified and published by pack_folder.sh.
rule pack_folder:
    input:
        blacklist=lambda w: FOLDERS[w.name]["blacklist"] or [],
        manifest=rules.hash_files.output.manifest,
        list=rules.hash_files.output.list,
        stat=rules.hash_files.output.stat,
    output:
        update(f"{PACK_OUT}/{{name}}/{{name}}.verified.txt"),
    params:
        source=lambda w: FOLDERS[w.name]["path"],
        algo=HASH,
        parts=lambda w: f"{PACK_OUT}/{w.name}/{w.name}.parts.{HASH}",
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
        "--out {params.parts:q} 2>&1 | tee {log:q}"

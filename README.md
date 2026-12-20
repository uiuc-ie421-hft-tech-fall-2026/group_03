# Group 3 FPGA projects

| Project | Folder and guide | Source branch at import |
| --- | --- | --- |
| Bonsai Hachi | [Bonsai U55C demo](bonsai-hachi/DEMO.md) | [pratyaygopal/bonsai-hachi · u55c-demo](https://github.com/pratyaygopal/bonsai-hachi/tree/u55c-demo) |
| Kyle’s FPGA transformer | [BitNet U55C demo](kyle-fpga/DEMO.md) | [kyleStadler1/fpga_transformer · u55c-demo](https://github.com/kyleStadler1/fpga_transformer/tree/u55c-demo) |
| Zeead’s FPGA transformer | [U55C run guide](zeead-fpga/docs/running-on-u55c.md) | [ZeeadSowelam/fpga_transformer · u55c-port-control](https://github.com/ZeeadSowelam/fpga_transformer/tree/u55c-port-control) |

Clone this repository with Git LFS installed to retrieve the Bonsai kernel object. Run each project's commands from its own folder.

## Browse the original history

The import preserves original commit IDs, authors, dates, and merge parents. Original commits use paths relative to their source repository. The three folder prefixes begin at the import commits.

Every published source branch is available as `origin/sources/<folder>/<branch>` and source tags use `sources/<folder>/<tag>`. For example, from the repository root:

```bash
git branch -r --list 'origin/sources/*'
git tag --list 'sources/*'
git log origin/sources/kyle-fpga/u55c-demo -- demo.sh
git log origin/sources/zeead-fpga/u55c-port-control -- docs/running-on-u55c.md
git log origin/sources/bonsai-hachi/u55c-demo -- deploy-hft.sh
```
